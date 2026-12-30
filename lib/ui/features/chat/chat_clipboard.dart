import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path_provider/path_provider.dart';

/// Copy, paste, and text selection for inbox chat on Windows and macOS.
bool get chatDesktopClipboard {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows;
}

/// A file or image taken from the system clipboard.
class ChatClipboardFile {
  const ChatClipboardFile({
    required this.name,
    required this.path,
    required this.size,
  });

  final String name;
  final String path;
  final int size;
}

/// Reads copied files, then a copied image, from the desktop clipboard.
Future<List<ChatClipboardFile>> readChatClipboardFiles() async {
  if (!chatDesktopClipboard) return const [];
  final files = await _clipboardFiles();
  if (files.isNotEmpty) return files;
  final image = await _clipboardImage();
  if (image == null) return const [];
  return [image];
}

/// Puts image bytes on the desktop clipboard.
Future<bool> writeChatClipboardImage(Uint8List bytes) async {
  if (!chatDesktopClipboard || bytes.isEmpty) return false;
  try {
    await Pasteboard.writeImage(bytes);
    return true;
  } on Object catch (error) {
    debugPrint('Chat image was not copied: $error');
    return false;
  }
}

Future<List<ChatClipboardFile>> _clipboardFiles() async {
  try {
    final paths = await Pasteboard.files();
    final files = <ChatClipboardFile>[];
    for (final path in paths) {
      if (path.trim().isEmpty) continue;
      if (await FileSystemEntity.isDirectory(path)) continue;
      final file = File(path);
      if (!await file.exists()) continue;
      final size = await file.length();
      if (size <= 0) continue;
      final name = file.uri.pathSegments.isEmpty
          ? 'file'
          : file.uri.pathSegments.last;
      files.add(
        ChatClipboardFile(
          name: name.isEmpty ? 'file' : name,
          path: path,
          size: size,
        ),
      );
    }
    return files;
  } on Object catch (error) {
    debugPrint('Clipboard files were not read: $error');
    return const [];
  }
}

Future<ChatClipboardFile?> _clipboardImage() async {
  try {
    final bytes = await Pasteboard.image;
    if (bytes == null || bytes.isEmpty) return null;
    final dir = await getTemporaryDirectory();
    final folder = Directory('${dir.path}/chat_uploads');
    if (!await folder.exists()) await folder.create(recursive: true);
    final name = 'pasted-image.png';
    final target = File(
      '${folder.path}/${DateTime.now().microsecondsSinceEpoch}_$name',
    );
    await target.writeAsBytes(bytes, flush: true);
    return ChatClipboardFile(name: name, path: target.path, size: bytes.length);
  } on Object catch (error) {
    debugPrint('Clipboard image was not read: $error');
    return null;
  }
}
