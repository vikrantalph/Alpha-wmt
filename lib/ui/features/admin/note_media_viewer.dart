import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../../data/firestore/task_manager_directory.dart';
import '../../core/alpha_theme.dart';

/// Shows a note's image, video, or audio inside the app.
Future<void> showNoteMediaViewer(
  BuildContext context,
  TaskManagerNoteFile file,
) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.88),
    builder: (context) => NoteMediaViewer(file: file),
  );
}

class NoteMediaViewer extends StatefulWidget {
  const NoteMediaViewer({super.key, required this.file});

  final TaskManagerNoteFile file;

  @override
  State<NoteMediaViewer> createState() => _NoteMediaViewerState();
}

class _NoteMediaViewerState extends State<NoteMediaViewer> {
  VideoPlayerController? _player;
  final WebviewController _windows = WebviewController();
  bool _windowsReady = false;
  bool _loading = true;
  String? _error;

  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  bool get _playable => widget.file.isVideo || widget.file.isAudio;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _player?.dispose();
    if (_isWindows) _windows.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_playable) {
      setState(() => _loading = false);
      return;
    }
    try {
      if (_isWindows) {
        final source = const HtmlEscape().convert(widget.file.url);
        final element = widget.file.isAudio ? 'audio' : 'video';
        await _windows.initialize();
        await _windows.setBackgroundColor(Colors.black);
        await _windows.loadStringContent('''
<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
html, body { margin: 0; height: 100%; background: #000; display: flex; align-items: center; justify-content: center; }
video { width: 100%; height: 100%; object-fit: contain; background: #000; }
audio { width: 90%; }
</style>
</head>
<body>
<$element src="$source" controls autoplay></$element>
</body>
</html>
''');
        if (!mounted) return;
        setState(() {
          _windowsReady = true;
          _loading = false;
        });
        return;
      }
      final uri = Uri.parse(widget.file.url);
      final controller = VideoPlayerController.networkUrl(uri);
      _player = controller;
      await controller.initialize();
      controller.addListener(() {
        if (mounted) setState(() {});
      });
      await controller.play();
      if (mounted) setState(() => _loading = false);
    } on Object catch (error, stack) {
      debugPrint('Note media was not shown: $error\n$stack');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = widget.file.isAudio
            ? 'This audio could not be played in the app.'
            : 'This video could not be played in the app.';
      });
    }
  }

  Future<void> _openOutside() async {
    final uri = Uri.tryParse(widget.file.url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  String _time(Duration value) {
    final minutes = value.inMinutes;
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final audio = widget.file.isAudio;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: audio ? 560 : 1100,
          maxHeight: audio ? 320 : 820,
        ),
        child: Column(
          mainAxisSize: audio ? MainAxisSize.min : MainAxisSize.max,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
              child: Row(
                children: [
                  Icon(
                    widget.file.isImage
                        ? Icons.image_outlined
                        : audio
                        ? Icons.audiotrack_outlined
                        : Icons.videocam_outlined,
                    size: 18,
                    color: AlphaColors.mist,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(15, weight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Open outside the app',
                    onPressed: _openOutside,
                    icon: const Icon(
                      Icons.open_in_new,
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
            if (audio)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
                child: _content(),
              )
            else
              Expanded(child: _content()),
            if (_playable &&
                !_isWindows &&
                _player != null &&
                !_loading &&
                _error == null)
              _controls(_player!),
          ],
        ),
      ),
    );
  }

  Widget _content() {
    if (_loading) {
      return const SizedBox(
        height: 120,
        child: Center(
          child: CircularProgressIndicator(color: AlphaColors.mist),
        ),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          _error!,
          textAlign: TextAlign.center,
          style: AlphaType.body(14, color: AlphaColors.mist),
        ),
      );
    }
    if (widget.file.isImage) {
      return InteractiveViewer(
        minScale: 0.5,
        maxScale: 5,
        child: Center(
          child: Image.network(
            widget.file.url,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stack) => Text(
              'This image could not be shown in the app.',
              style: AlphaType.body(14, color: AlphaColors.mist),
            ),
            loadingBuilder: (context, child, progress) => progress == null
                ? child
                : const Center(
                    child: CircularProgressIndicator(color: AlphaColors.mist),
                  ),
          ),
        ),
      );
    }
    if (_isWindows) {
      return SizedBox(
        height: widget.file.isAudio ? 80 : 520,
        child: _windowsReady ? Webview(_windows) : const SizedBox.shrink(),
      );
    }
    final controller = _player;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    if (widget.file.isAudio) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: const BoxDecoration(
              color: AlphaColors.white,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.audiotrack,
              size: 34,
              color: AlphaColors.black,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            controller.value.isPlaying ? 'Playing' : 'Paused',
            style: AlphaType.body(13, color: AlphaColors.mute),
          ),
        ],
      );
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
