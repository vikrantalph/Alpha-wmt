import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../domain/models/chat.dart';
import 'chat_media.dart';

/// Chat attachments live in `chat/files/{room}/{id}` as base64.
/// Older attachments can point at a download URL.
///
/// A file is read from the server once and saved on this device. Later
/// views and opens use that saved copy.
class ChatFiles {
  static final Map<String, Future<File?>> _pending = {};

  static String _key(ChatMessage message) {
    if (message.mediaId.isNotEmpty) {
      return '${message.mediaSourceRoom}/${message.mediaId}';
    }
    return '${message.roomId}/url/${_urlKey(message.mediaUrl)}';
  }

  static Future<File?> fetch(ChatMessage message, String databaseUrl) async {
    if (message.mediaId.isEmpty && message.mediaUrl.isEmpty) return null;
    final key = _key(message);
    final running = _pending[key];
    if (running != null) {
      final file = await running;
      if (file != null && await file.exists() && await file.length() > 0) {
        return file;
      }
      _pending.remove(key);
    }
    final request = _fetch(message, databaseUrl);
    _pending[key] = request;
    final file = await request;
    if (file == null) _pending.remove(key);
    return file;
  }

  static Future<File?> _fetch(ChatMessage message, String databaseUrl) async {
    try {
      final saved = await _existing(message);
      if (saved != null) return saved;
      final file = await _local(message);
      final Uint8List bytes;
      if (message.mediaId.isNotEmpty) {
        final db = FirebaseDatabase.instanceFor(
          app: Firebase.app(),
          databaseURL: databaseUrl,
        );
        final snap = await db
            .ref(
              'chat/files/${message.mediaSourceRoom}/${message.mediaId}/data',
            )
            .get();
        final raw = snap.value;
        if (raw is! String || raw.isEmpty) return null;
        bytes = base64Decode(raw);
      } else {
        final uri = Uri.tryParse(message.mediaUrl);
        if (uri == null) return null;
        final client = http.Client();
        try {
          final response = await client.send(http.Request('GET', uri));
          if (response.statusCode < 200 || response.statusCode >= 300) {
            return null;
          }
          final partial = File('${file.path}.part');
          final sink = partial.openWrite();
          try {
            await sink.addStream(response.stream);
          } finally {
            await sink.close();
          }
          if (await partial.length() == 0) {
            await partial.delete();
            return null;
          }
          if (await file.exists()) await file.delete();
          await partial.rename(file.path);
          return file;
        } finally {
          client.close();
        }
      }
      if (bytes.isEmpty) return null;
      await _write(file, bytes);
      return file;
    } on Object catch (error, stack) {
      debugPrint('Chat file was not read: $error\n$stack');
      return null;
    }
  }

  /// Keeps a file the sender just picked, so it is not downloaded again.
  static Future<void> keep(ChatMessage message, Uint8List bytes) async {
    try {
      final file = await _local(message);
      await _write(file, bytes);
    } on Object catch (error) {
      debugPrint('Chat file was not cached: $error');
    }
  }

  /// Keeps a sent file from disk without reading all of it into memory.
  static Future<void> keepFile(ChatMessage message, PreparedMedia media) async {
    try {
      final target = await _local(message);
      final source = media.file;
      if (source != null) {
        final partial = File('${target.path}.part');
        await source.copy(partial.path);
        if (await target.exists()) await target.delete();
        await partial.rename(target.path);
        return;
      }
      final bytes = media.bytes;
      if (bytes != null) await _write(target, bytes);
    } on Object catch (error) {
      debugPrint('Chat file was not cached: $error');
    }
  }

  static Future<void> _write(File file, Uint8List bytes) async {
    final partial = File('${file.path}.part');
    await partial.writeAsBytes(bytes, flush: true);
    if (await file.exists()) await file.delete();
    await partial.rename(file.path);
  }

  static String _urlKey(String url) {
    var hash = 0x811c9dc5;
    for (final unit in utf8.encode(url)) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static String _safeRoom(String roomId) =>
      roomId.replaceAll(RegExp(r'[^\w-]'), '_');

  static String _fileName(ChatMessage message) {
    final name = message.mediaName.replaceAll(RegExp(r'[^\w.\- ]'), '_');
    if (message.mediaId.isNotEmpty) {
      final id = message.mediaId.replaceAll(RegExp(r'[^\w-]'), '_');
      return name.isEmpty ? id : '${id}_$name';
    }
    final key = _urlKey(message.mediaUrl);
    if (name.isNotEmpty) return 'url_${key}_$name';
    final path = Uri.tryParse(message.mediaUrl)?.path ?? '';
    final dot = path.lastIndexOf('.');
    final extension = dot >= 0 && path.length - dot <= 6
        ? path.substring(dot).replaceAll(RegExp(r'[^\w.]'), '')
        : '';
    return 'url_$key$extension';
  }

  static Future<Directory> _dir(ChatMessage message) async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(
      '${base.path}/chat_live/files/${_safeRoom(message.mediaSourceRoom)}',
    );
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  static Future<File> _local(ChatMessage message) async {
    final dir = await _dir(message);
    return File('${dir.path}/${_fileName(message)}');
  }

  /// Finds a copy already saved for this attachment, including copies saved
  /// under an earlier file name.
  static Future<File?> _existing(ChatMessage message) async {
    final file = await _local(message);
    if (await file.exists() && await file.length() > 0) return file;
    if (message.mediaId.isEmpty) return null;
    final dir = await _dir(message);
    final prefix = '${message.mediaId.replaceAll(RegExp(r'[^\w-]'), '_')}_';
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.startsWith(prefix) || name.endsWith('.part')) continue;
      if (await entity.length() > 0) return entity;
    }
    return null;
  }
}
