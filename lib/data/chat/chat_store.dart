import 'dart:convert';
import 'dart:io';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/chat.dart';
import 'message_log.dart';

class ChatState {
  const ChatState({this.rooms = const [], this.marks = const {}});

  final List<ChatRoom> rooms;

  /// Room id to the last message time this person has seen.
  final Map<String, int> marks;
}

/// Keeps rooms, messages and locally hidden messages in a Hive box,
/// so the next open does not read them from the server again.
class ChatStore {
  static const _boxName = 'chat_local';
  static Box<String>? _box;
  static Future<void>? _opening;

  static Future<Box<String>> _open() async {
    final existing = _box;
    if (existing != null && existing.isOpen) return existing;
    _opening ??= () async {
      await Hive.initFlutter();
      _box = await Hive.openBox<String>(_boxName);
    }();
    try {
      await _opening;
    } catch (_) {
      _opening = null;
      rethrow;
    }
    return _box!;
  }

  static String _key(String employeeId, String name) =>
      '${chatKey(employeeId)}/$name';

  static String _safe(String roomId) =>
      roomId.replaceAll(RegExp(r'[^\w-]'), '_');

  static Future<Directory> _legacyRoot(String employeeId) async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/chat_live/${chatKey(employeeId)}');
  }

  static Future<String?> _legacy(String employeeId, String file) async {
    try {
      final source = File('${(await _legacyRoot(employeeId)).path}/$file');
      if (!source.existsSync()) return null;
      return await source.readAsString();
    } on Object {
      return null;
    }
  }

  static Future<ChatState> loadState(String employeeId) async {
    try {
      final box = await _open();
      final key = _key(employeeId, 'state');
      var text = box.get(key);
      if (text == null) {
        text = await _legacy(employeeId, 'state.json');
        if (text != null) await box.put(key, text);
      }
      if (text == null) return const ChatState();
      final raw = jsonDecode(text);
      if (raw is! Map) return const ChatState();
      final rooms = <ChatRoom>[];
      final rawRooms = raw['rooms'];
      if (rawRooms is List) {
        for (final item in rawRooms) {
          if (item is! Map) continue;
          final room = ChatRoom.fromJson(Map<String, dynamic>.from(item));
          if (room != null) rooms.add(room);
        }
      }
      final marks = <String, int>{};
      final rawMarks = raw['marks'];
      if (rawMarks is Map) {
        for (final entry in rawMarks.entries) {
          final value = entry.value;
          if (value is num) marks[entry.key.toString()] = value.toInt();
        }
      }
      return ChatState(rooms: rooms, marks: marks);
    } on Object {
      return const ChatState();
    }
  }

  static Future<void> saveState(
    String employeeId, {
    required List<ChatRoom> rooms,
    required Map<String, int> marks,
  }) async {
    try {
      final box = await _open();
      await box.put(
        _key(employeeId, 'state'),
        jsonEncode({
          'rooms': [for (final room in rooms) room.toJson()],
          'marks': marks,
        }),
      );
    } on Object {
      return;
    }
  }

  static Future<MessageLog> loadLog(String employeeId, String roomId) async {
    final log = MessageLog();
    try {
      final box = await _open();
      final key = _key(employeeId, 'log/${_safe(roomId)}');
      var text = box.get(key);
      if (text == null) {
        text = await _legacy(employeeId, '${_safe(roomId)}.json');
        if (text != null) await box.put(key, text);
      }
      if (text == null) return log;
      final raw = jsonDecode(text);
      if (raw is! Map) return log;
      final messages = raw['messages'];
      if (messages is List) {
        for (final item in messages) {
          if (item is! Map) continue;
          final message = ChatMessage.fromJson(
            Map<String, dynamic>.from(item),
            roomId: roomId,
          );
          if (message != null) log.upsert(message);
        }
      }
      final mark = raw['watermark'];
      if (mark is num && mark.toInt() > log.watermark) {
        log.watermark = mark.toInt();
      }
      log.hasOlder = raw['has_older'] == true;
    } on Object {
      return log;
    }
    return log;
  }

  static Future<void> saveLog(
    String employeeId,
    String roomId,
    MessageLog log,
  ) async {
    try {
      final box = await _open();
      await box.put(
        _key(employeeId, 'log/${_safe(roomId)}'),
        jsonEncode({
          'watermark': log.watermark,
          'has_older': log.hasOlder,
          'messages': [for (final item in log.items) item.toJson()],
        }),
      );
    } on Object {
      return;
    }
  }

  /// Saved AI helper conversation for one chat message on this device.
  static Future<String?> loadAiHelper(
    String employeeId,
    String messageKey,
  ) async {
    try {
      final box = await _open();
      return box.get(_key(employeeId, 'ai/${_safe(messageKey)}'));
    } on Object {
      return null;
    }
  }

  static Future<void> saveAiHelper(
    String employeeId,
    String messageKey,
    String value,
  ) async {
    try {
      final box = await _open();
      await box.put(_key(employeeId, 'ai/${_safe(messageKey)}'), value);
    } on Object {
      return;
    }
  }

  /// Messages this person chose to hide for themselves, as `room/message`.
  static Future<Set<String>> loadHidden(String employeeId) async {
    try {
      final box = await _open();
      final text = box.get(_key(employeeId, 'hidden'));
      if (text == null) return {};
      final raw = jsonDecode(text);
      if (raw is! List) return {};
      return {for (final item in raw) item.toString()};
    } on Object {
      return {};
    }
  }

  static Future<void> saveHidden(String employeeId, Set<String> hidden) async {
    try {
      final box = await _open();
      await box.put(_key(employeeId, 'hidden'), jsonEncode(hidden.toList()));
    } on Object {
      return;
    }
  }
}
