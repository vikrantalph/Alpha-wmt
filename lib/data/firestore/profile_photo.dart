import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import '../chat/chat_media.dart';

/// Display picture stored on `user/{employeeId}` and in Storage.
abstract final class ProfilePhoto {
  static CollectionReference<Map<String, dynamic>> get _users =>
      FirebaseFirestore.instance.collection('user');

  static const maxBytes = 8 * 1024 * 1024;

  /// Employee id to the saved photo address. Empty means initials stay.
  static final Map<String, String> urls = {};

  /// Bumps when a photo is saved or the directory is read.
  static final changes = ValueNotifier<int>(0);

  static String of(String employeeId) {
    final id = employeeId.trim().toUpperCase();
    if (id.isEmpty) return '';
    return urls[id] ?? '';
  }

  @visibleForTesting
  static void clear() {
    urls.clear();
    changes.value++;
  }

  static void remember(String employeeId, String url) {
    final id = employeeId.trim().toUpperCase();
    if (id.isEmpty) return;
    final next = url.trim();
    if (urls[id] == next) return;
    if (next.isEmpty) {
      urls.remove(id);
    } else {
      urls[id] = next;
    }
    changes.value++;
  }

  /// Reads every saved display picture once.
  static Future<void> loadAll() async {
    try {
      final snapshot = await _users.get();
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final id = (data['employee_id'] ?? doc.id).toString().trim();
        final url = data['photo_url']?.toString().trim() ?? '';
        if (id.isEmpty || url.isEmpty) continue;
        urls[id.toUpperCase()] = url;
      }
      changes.value++;
    } on Object catch (error, stack) {
      debugPrint('Profile photos were not read: $error\n$stack');
    }
  }

  static Future<String> read(String employeeId) async {
    final id = employeeId.trim();
    if (id.isEmpty) return '';
    try {
      final doc = await _users.doc(id).get();
      final url = doc.data()?['photo_url']?.toString().trim() ?? '';
      if (url.isNotEmpty) remember(id, url);
      return url;
    } on Object catch (error, stack) {
      debugPrint('Profile photo was not read: $error\n$stack');
      return '';
    }
  }

  /// Compresses [bytes] and saves them as this person's display picture.
  static Future<String?> upload({
    required String employeeId,
    required String name,
    required Uint8List bytes,
  }) async {
    final id = employeeId.trim();
    if (id.isEmpty || bytes.isEmpty) return null;
    if (!ChatMedia.isImage(name)) return null;
    try {
      final prepared = await ChatMedia.prepare(
        name: name,
        bytes: bytes,
        quality: 75,
      );
      final data = prepared.bytes ?? bytes;
      final type = prepared.contentType;
      final extension = type == 'image/png'
          ? 'png'
          : type == 'image/webp'
          ? 'webp'
          : type == 'image/gif'
          ? 'gif'
          : 'jpg';
      final safeId = id.replaceAll(RegExp(r'[^\w.\-]'), '_');
      final ref = FirebaseStorage.instance.ref('user/$safeId/dp.$extension');
      await ref.putData(
        data,
        SettableMetadata(
          contentType: type.startsWith('image/') ? type : 'image/jpeg',
          contentDisposition: 'inline; filename="dp.$extension"',
        ),
      );
      final url = await ref.getDownloadURL();
      final stamped = url.contains('?')
          ? '$url&v=${DateTime.now().millisecondsSinceEpoch}'
          : '$url?v=${DateTime.now().millisecondsSinceEpoch}';
      await _users.doc(id).set({'photo_url': stamped}, SetOptions(merge: true));
      remember(id, stamped);
      return stamped;
    } on Object catch (error, stack) {
      debugPrint('Profile photo was not saved: $error\n$stack');
      return null;
    }
  }
}
