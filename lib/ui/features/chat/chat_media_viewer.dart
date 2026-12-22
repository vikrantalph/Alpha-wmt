import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../../data/chat/chat_directory.dart';
import '../../../data/chat/chat_files.dart';
import '../../../data/chat/chat_media.dart';
import '../../../domain/models/chat.dart';
import '../../core/alpha_theme.dart';
import 'chat_message.dart';

bool chatMediaIsImage(ChatMessage message) {
  if (!message.hasMedia) return false;
  final name = _mediaName(message);
  return message.isImage ||
      name.toLowerCase().endsWith('.gif') ||
      ChatMedia.isImage(name);
}

bool chatMediaIsVideo(ChatMessage message) {
  return message.hasMedia && ChatMedia.isVideo(_mediaName(message));
}

String _mediaName(ChatMessage message) {
  if (message.mediaName.isNotEmpty) return message.mediaName;
  return Uri.tryParse(message.mediaUrl)?.path ?? '';
}

/// Shows an image or video inside the app.
Future<void> showChatMediaViewer(BuildContext context, ChatMessage message) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.88),
    builder: (context) => ChatMediaViewer(message: message),
  );
}

class ChatMediaViewer extends StatefulWidget {
  const ChatMediaViewer({super.key, required this.message});

  final ChatMessage message;

  @override
  State<ChatMediaViewer> createState() => _ChatMediaViewerState();
}

class _ChatMediaViewerState extends State<ChatMediaViewer> {
  File? _file;
  bool _loading = true;
  String? _error;
  VideoPlayerController? _video;
  final WebviewController _windows = WebviewController();
  bool _windowsReady = false;

  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  bool get _videoMedia => chatMediaIsVideo(widget.message);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _video?.dispose();
    if (_isWindows) _windows.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final file = await ChatFiles.fetch(widget.message, chatDatabaseUrl);
      if (!mounted) return;
      if (file == null) {
        setState(() {
          _loading = false;
          _error = 'This file could not be loaded.';
        });
        return;
      }
      _file = file;
      if (_videoMedia) {
        if (_isWindows) {
          await _windows.initialize();
          await _windows.setBackgroundColor(Colors.black);
          await _windows.addVirtualHostNameMapping(
            'chat-media.local',
            file.parent.path,
            WebviewHostResourceAccessKind.allow,
          );
          final name = Uri.encodeComponent(file.uri.pathSegments.last);
          final source = 'https://chat-media.local/$name';
          await _windows.loadStringContent('''
<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
html, body { margin: 0; height: 100%; background: #000; }
video { width: 100%; height: 100%; object-fit: contain; background: #000; }
</style>
</head>
<body>
<video src="$source" controls autoplay playsinline></video>
</body>
</html>
''');
          if (mounted) {
            setState(() {
              _windowsReady = true;
              _loading = false;
            });
          }
          return;
        }
        final controller = VideoPlayerController.file(file);
        _video = controller;
        await controller.initialize();
        await controller.play();
        controller.addListener(() {
          if (mounted) setState(() {});
        });
      }
      if (mounted) setState(() => _loading = false);
    } on Object catch (error, stack) {
      debugPrint('Chat media was not shown: $error\n$stack');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _videoMedia
            ? 'This video could not be played in the app.'
            : 'This image could not be shown in the app.';
      });
    }
  }

  String _time(Duration value) {
    final minutes = value.inMinutes;
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.message.mediaName.isEmpty
        ? (_videoMedia ? 'Video' : 'Image')
        : widget.message.mediaName;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 820),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(15, weight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Download',
                    onPressed: () => downloadChatMedia(context, widget.message),
                    icon: const Icon(
                      Icons.download_outlined,
                      color: AlphaColors.white,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: AlphaColors.white),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AlphaColors.line),
            Expanded(child: _content()),
            if (_videoMedia && !_isWindows && _video != null && !_loading)
              _controls(_video!),
          ],
        ),
      ),
    );
  }

  Widget _content() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AlphaColors.mist),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: AlphaType.body(14, color: AlphaColors.mist),
          ),
        ),
      );
    }
    final file = _file;
    if (file == null) return const SizedBox.shrink();
    if (!_videoMedia) {
      return InteractiveViewer(
        minScale: 0.5,
        maxScale: 5,
        child: Center(
          child: Image.file(
            file,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stack) => Text(
              'This image could not be shown in the app.',
              style: AlphaType.body(14, color: AlphaColors.mist),
            ),
          ),
        ),
      );
    }
    if (_isWindows) {
      return _windowsReady ? Webview(_windows) : const SizedBox.shrink();
    }
    final controller = _video;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    return Center(
      child: GestureDetector(
        onTap: () {
          controller.value.isPlaying ? controller.pause() : controller.play();
        },
        child: AspectRatio(
          aspectRatio: controller.value.aspectRatio == 0
              ? 16 / 9
              : controller.value.aspectRatio,
          child: VideoPlayer(controller),
        ),
      ),
    );
  }

  Widget _controls(VideoPlayerController controller) {
    final value = controller.value;
    final duration = value.duration.inMilliseconds;
    final position = value.position.inMilliseconds.clamp(
      0,
      duration == 0 ? 0 : duration,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 16, 8),
      child: Row(
        children: [
          IconButton(
            tooltip: value.isPlaying ? 'Pause' : 'Play',
            onPressed: () {
              value.isPlaying ? controller.pause() : controller.play();
            },
            icon: Icon(
              value.isPlaying ? Icons.pause : Icons.play_arrow,
              color: AlphaColors.white,
            ),
          ),
          Text(
            _time(value.position),
            style: AlphaType.body(12, color: AlphaColors.mist),
          ),
          Expanded(
            child: Slider(
              value: position.toDouble(),
              max: duration == 0 ? 1 : duration.toDouble(),
              activeColor: AlphaColors.white,
              inactiveColor: AlphaColors.line,
              onChanged: (next) {
                controller.seekTo(Duration(milliseconds: next.round()));
              },
            ),
          ),
          Text(
            _time(value.duration),
            style: AlphaType.body(12, color: AlphaColors.mist),
          ),
        ],
      ),
    );
  }
}
