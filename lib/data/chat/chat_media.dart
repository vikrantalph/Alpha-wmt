import 'dart:io';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:video_compress/video_compress.dart';

class PreparedMedia {
  const PreparedMedia({
    required this.name,
    required this.contentType,
    this.bytes,
    this.file,
  });

  final String name;
  final Uint8List? bytes;

  /// File on disk. Large files are uploaded from here without loading them
  /// into memory.
  final File? file;
  final String contentType;

  Future<int> length() async {
    final data = bytes;
    if (data != null) return data.length;
    final source = file;
    if (source != null && await source.exists()) return source.length();
    return 0;
  }
}

class ChatUpload {
  ChatUpload({required this.name, required this.roomId, this.inThread = ''});

  final String name;
  final String roomId;
  final String inThread;
  double progress = 0;
  String stage = 'Preparing';
}

/// Prepares photos and videos at the chosen quality and uploads chat media
/// to Firebase Storage.
abstract final class ChatMedia {
  static const qualities = [25, 50, 75, 100];

  static bool isImage(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.heic') ||
        lower.endsWith('.bmp');
  }

  static bool isVideo(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.3gp');
  }

  static bool hasQuality(String name) => isImage(name) || isVideo(name);

  static String contentType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.heic')) return 'image/heic';
    if (lower.endsWith('.bmp')) return 'image/bmp';
    if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) return 'video/mp4';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.avi')) return 'video/x-msvideo';
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.3gp')) return 'video/3gpp';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.txt')) return 'text/plain';
    return 'application/octet-stream';
  }

  /// Prepares a file stored at [path].
  static Future<PreparedMedia> prepareFile({
    required String name,
    required String path,
    required int quality,
  }) async {
    final source = File(path);
    final original = PreparedMedia(
      name: name,
      file: source,
      contentType: contentType(name),
    );
    if (quality >= 100) return original;
    try {
      if (isImage(name)) {
        final size = await source.length();
        // Decoding a very large image can exhaust memory.
        if (size > 40 * 1024 * 1024) return original;
        return await _image(
          name,
          await source.readAsBytes(),
          quality,
          original,
        );
      }
      if (isVideo(name)) {
        return await _videoFile(name, source, quality, original);
      }
    } on Object catch (error, stack) {
      debugPrint('Media quality was not changed: $error\n$stack');
    }
    return original;
  }

  static Future<PreparedMedia> prepare({
    required String name,
    required Uint8List bytes,
    required int quality,
  }) async {
    final original = PreparedMedia(
      name: name,
      bytes: bytes,
      contentType: contentType(name),
    );
    if (quality >= 100) return original;
    try {
      if (isImage(name)) return await _image(name, bytes, quality, original);
      if (isVideo(name)) return await _video(name, bytes, quality, original);
    } on Object catch (error, stack) {
      debugPrint('Media quality was not changed: $error\n$stack');
    }
    return original;
  }

  static Future<PreparedMedia> _image(
    String name,
    Uint8List bytes,
    int quality,
    PreparedMedia original,
  ) async {
    final result = await compute(_compressImage, _ImageJob(bytes, quality));
    if (result == null || result.length >= bytes.length) return original;
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    return PreparedMedia(
      name: '$base.jpg',
      bytes: result,
      contentType: 'image/jpeg',
    );
  }

  static Future<PreparedMedia> _video(
    String name,
    Uint8List bytes,
    int quality,
    PreparedMedia original,
  ) async {
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux) {
      return original;
    }
    final dir = await getTemporaryDirectory();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final extension = name.contains('.')
        ? name.substring(name.lastIndexOf('.'))
        : '.mp4';
    final source = File('${dir.path}/upload_$stamp$extension');
    await source.writeAsBytes(bytes, flush: true);
    try {
      return await _videoFile(name, source, quality, original);
    } finally {
      if (await source.exists()) await source.delete();
    }
  }

  static Future<PreparedMedia> _videoFile(
    String name,
    File source,
    int quality,
    PreparedMedia original,
  ) async {
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux) {
      return original;
    }
    final originalSize = await source.length();
    final level = switch (quality) {
      <= 25 => VideoQuality.LowQuality,
      <= 50 => VideoQuality.MediumQuality,
      _ => VideoQuality.Res1280x720Quality,
    };
    final info = await VideoCompress.compressVideo(
      source.path,
      quality: level,
      deleteOrigin: false,
      includeAudio: true,
    );
    final output = info?.file;
    if (output == null || !await output.exists()) return original;
    final compressed = await output.length();
    if (compressed == 0 || compressed >= originalSize) return original;
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    return PreparedMedia(
      name: '$base.mp4',
      file: output,
      contentType: 'video/mp4',
    );
  }

  static Future<String> upload({
    required String roomId,
    required String id,
    required PreparedMedia media,
    required void Function(double progress) onProgress,
  }) async {
    final safeName = media.name.replaceAll(RegExp(r'[^\w.\- ]'), '_');
    final safeRoom = roomId.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final ref = FirebaseStorage.instance.ref(
      'chat/$safeRoom/$id/${safeName.isEmpty ? 'file' : safeName}',
    );
    final metadata = SettableMetadata(
      contentType: media.contentType,
      contentDisposition: 'inline; filename="${safeName.replaceAll('"', '')}"',
    );
    final source = media.file;
    final task = source != null
        ? ref.putFile(source, metadata)
        : ref.putData(media.bytes ?? Uint8List(0), metadata);
    final subscription = task.snapshotEvents.listen((snapshot) {
      final total = snapshot.totalBytes;
      if (total <= 0) return;
      onProgress((snapshot.bytesTransferred / total).clamp(0, 1));
    });
    try {
      await task;
      onProgress(1);
      return await ref.getDownloadURL();
    } finally {
      await subscription.cancel();
    }
  }
}

class _ImageJob {
  const _ImageJob(this.bytes, this.quality);

  final Uint8List bytes;
  final int quality;
}

Uint8List? _compressImage(_ImageJob job) {
  final decoded = img.decodeImage(job.bytes);
  if (decoded == null) return null;
  final scale = switch (job.quality) {
    <= 25 => 0.5,
    <= 50 => 0.7,
    _ => 0.85,
  };
  final resized = scale < 1
      ? img.copyResize(
          decoded,
          width: (decoded.width * scale).round().clamp(1, decoded.width),
          interpolation: img.Interpolation.average,
        )
      : decoded;
  return Uint8List.fromList(img.encodeJpg(resized, quality: job.quality));
}
