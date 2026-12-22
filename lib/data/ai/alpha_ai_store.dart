import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

class AlphaAiAttachment {
  const AlphaAiAttachment({
    required this.name,
    required this.path,
    required this.size,
  });

  final String name;
  final String path;
  final int size;

  Map<String, Object> toJson() => {'name': name, 'path': path, 'size': size};

  static AlphaAiAttachment? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name']?.toString() ?? '';
    final path = raw['path']?.toString() ?? '';
    if (name.isEmpty && path.isEmpty) return null;
    final size = raw['size'];
    return AlphaAiAttachment(
      name: name.isEmpty ? 'File' : name,
      path: path,
      size: size is num ? size.toInt() : 0,
    );
  }
}

class AlphaAiMessage {
  AlphaAiMessage({
    required this.id,
    required this.fromUser,
    required this.text,
    required this.at,
    this.attachments = const [],
    this.failed = false,
    this.error = '',
  });

  final String id;
  final bool fromUser;
  String text;
  final int at;
  final List<AlphaAiAttachment> attachments;
  bool failed;
  String error;

  Map<String, Object> toJson() => {
    'id': id,
    'from_user': fromUser,
    'text': text,
    'at': at,
    'attachments': [for (final item in attachments) item.toJson()],
    'failed': failed,
    'error': error,
  };

  static AlphaAiMessage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final files = raw['attachments'];
    final at = raw['at'];
    return AlphaAiMessage(
      id: id,
      fromUser: raw['from_user'] == true,
      text: raw['text']?.toString() ?? '',
      at: at is num ? at.toInt() : 0,
      attachments: [
        if (files is List)
          for (final item in files) ?AlphaAiAttachment.fromJson(item),
      ],
      failed: raw['failed'] == true,
      error: raw['error']?.toString() ?? '',
    );
  }
}

class AlphaAiChat {
  AlphaAiChat({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.rememberContext = true,
    this.summary = '',
    List<AlphaAiMessage>? messages,
  }) : messages = messages ?? [];

  final String id;
  String title;
  final int createdAt;
  int updatedAt;

  /// When false, earlier messages in this chat are not sent with a new question.
  bool rememberContext;

  /// Short memory of older messages that no longer fit in the request.
  String summary;
  final List<AlphaAiMessage> messages;

  String get preview {
    for (final message in messages.reversed) {
      if (message.text.trim().isNotEmpty) return message.text.trim();
      if (message.attachments.isNotEmpty) return message.attachments.first.name;
    }
    return 'No messages yet';
  }

  Map<String, Object> toJson() => {
    'id': id,
    'title': title,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'remember_context': rememberContext,
    'summary': summary,
    'messages': [for (final message in messages) message.toJson()],
  };

  static AlphaAiChat? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final created = raw['created_at'];
    final updated = raw['updated_at'];
    final messages = raw['messages'];
    return AlphaAiChat(
      id: id,
      title: raw['title']?.toString().trim().isNotEmpty == true
          ? raw['title'].toString()
          : 'New chat',
      createdAt: created is num ? created.toInt() : 0,
      updatedAt: updated is num ? updated.toInt() : 0,
      rememberContext: raw['remember_context'] != false,
      summary: raw['summary']?.toString() ?? '',
      messages: [
        if (messages is List)
          for (final item in messages) ?AlphaAiMessage.fromJson(item),
      ],
    );
  }
}

/// Alpha AI conversations stay on this device in Hive.
class AlphaAiStore {
  static const _boxName = 'alpha_ai_local';
  static Box<String>? _box;
  static Future<void>? _opening;

  static String _owner(String employeeId) {
    final id = employeeId.trim().toUpperCase();
    return id.isEmpty ? 'unknown' : id.replaceAll(RegExp(r'[^\w-]'), '_');
  }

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

  static Future<List<AlphaAiChat>> load(String employeeId) async {
    try {
      final box = await _open();
      final text = box.get('${_owner(employeeId)}/chats');
      if (text == null) return [];
      final raw = jsonDecode(text);
      if (raw is! List) return [];
      final chats = [for (final item in raw) ?AlphaAiChat.fromJson(item)]
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return chats;
    } on Object catch (error) {
      debugPrint('Alpha AI chats were not read: $error');
      return [];
    }
  }

  static Future<bool> save(String employeeId, List<AlphaAiChat> chats) async {
    try {
      final box = await _open();
      await box.put(
        '${_owner(employeeId)}/chats',
        jsonEncode([for (final chat in chats) chat.toJson()]),
      );
      return true;
    } on Object catch (error) {
      debugPrint('Alpha AI chats were not saved: $error');
      return false;
    }
  }

  /// Copies an attachment into local storage so later questions can use it.
  static Future<AlphaAiAttachment?> keepFile({
    required String employeeId,
    required String chatId,
    required String name,
    required Uint8List bytes,
  }) async {
    try {
      final base = await getApplicationSupportDirectory();
      final safeChat = chatId.replaceAll(RegExp(r'[^\w-]'), '_');
      final dir = Directory(
        '${base.path}/alpha_ai/${_owner(employeeId)}/$safeChat',
      );
      if (!dir.existsSync()) await dir.create(recursive: true);
      final safeName = name.replaceAll(RegExp(r'[^\w.\- ]'), '_');
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final file = File('${dir.path}/${stamp}_$safeName');
      await file.writeAsBytes(bytes, flush: true);
      return AlphaAiAttachment(name: name, path: file.path, size: bytes.length);
    } on Object catch (error) {
      debugPrint('Alpha AI attachment was not saved: $error');
      return null;
    }
  }

  static Future<void> removeFiles(String employeeId, String chatId) async {
    try {
      final base = await getApplicationSupportDirectory();
      final safeChat = chatId.replaceAll(RegExp(r'[^\w-]'), '_');
      final dir = Directory(
        '${base.path}/alpha_ai/${_owner(employeeId)}/$safeChat',
      );
      if (dir.existsSync()) await dir.delete(recursive: true);
    } on Object catch (error) {
      debugPrint('Alpha AI attachments were not removed: $error');
    }
  }
}
