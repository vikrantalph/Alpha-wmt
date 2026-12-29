import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../../domain/models/youtube.dart';
import '../../core/alpha_theme.dart';

/// YouTube wants the embedding app id as an HTTPS origin. A youtube.com
/// origin is rejected with error 152-4.
const youtubePlayerOrigin = 'https://com.thealphagency.wmt';

/// Plays one YouTube video in the desktop web view.
class YoutubePlayer extends StatefulWidget {
  const YoutubePlayer({
    super.key,
    required this.videoId,
    required this.playing,
    required this.positionMs,
    required this.controls,
    required this.sync,
    required this.seekEpoch,
    required this.onEvent,
    required this.onOpened,
    required this.onClosed,
  });

  final String videoId;
  final bool playing;
  final int positionMs;
  final bool controls;
  final bool sync;
  final int seekEpoch;
  final ValueChanged<YoutubeEvent> onEvent;
  final VoidCallback onOpened;
  final VoidCallback onClosed;

  @override
  State<YoutubePlayer> createState() => YoutubePlayerState();
}

class YoutubePlayerState extends State<YoutubePlayer> {
  WebViewController? _mac;
  final WebviewController _windows = WebviewController();
  StreamSubscription<dynamic>? _windowsMessages;
  bool _windowsReady = false;
  bool _pageReady = false;
  String? _error;
  String _loaded = '';
  HttpServer? _server;
  String _origin = youtubePlayerOrigin;

  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    widget.onOpened();
    _start();
  }

  @override
  void didUpdateWidget(YoutubePlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId != widget.videoId ||
        oldWidget.controls != widget.controls) {
      _load();
      return;
    }
    if (oldWidget.seekEpoch != widget.seekEpoch ||
        (widget.sync &&
            (oldWidget.playing != widget.playing ||
                (oldWidget.positionMs - widget.positionMs).abs() > 1200))) {
      apply(widget.playing, widget.positionMs);
    }
  }

  @override
  void dispose() {
    widget.onClosed();
    _windowsMessages?.cancel();
    if (_isWindows) _windows.dispose();
    unawaited(_server?.close(force: true) ?? Future.value());
    super.dispose();
  }

  Future<void> _start() async {
    try {
      if (!_isWindows && WebViewPlatform.instance == null) {
        if (mounted) {
          setState(() => _error = 'This video could not be opened.');
        }
        return;
      }
      if (_isWindows) {
        await _windows.initialize();
        _windowsMessages = _windows.webMessage.listen(_onMessage);
        if (mounted) setState(() => _windowsReady = true);
      } else {
        final controller = WebViewController();
        await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
        await controller.addJavaScriptChannel(
          'AlphaVideo',
          onMessageReceived: (message) => _onMessage(message.message),
        );
        await controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              final scheme =
                  Uri.tryParse(request.url)?.scheme.toLowerCase() ?? '';
              // YouTube loads the player from several Google hosts. Blocking
              // any of them leaves the page on a spinner.
              if (scheme.isEmpty || scheme == 'http' || scheme == 'https') {
                return NavigationDecision.navigate;
              }
              return NavigationDecision.prevent;
            },
          ),
        );
        _mac = controller;
        if (mounted) setState(() {});
      }
      await _load();
    } on Object catch (error) {
      debugPrint('YouTube player failed: $error');
      if (mounted) {
        setState(() => _error = 'This video could not be opened.');
      }
    }
  }

  Future<void> _load() async {
    _pageReady = false;
    _loaded = widget.videoId;
    final html = youtubePlayerHtml(
      videoId: widget.videoId,
      playing: widget.playing,
      startMs: widget.positionMs,
      controls: widget.controls,
      origin: _origin,
    );
    try {
      if (_isWindows) {
        if (_windowsReady) await _loadWindows(html);
      } else {
        await _mac?.loadHtmlString(html, baseUrl: '$youtubePlayerOrigin/');
      }
    } on Object catch (error) {
      debugPrint('YouTube video was not loaded: $error');
      if (mounted) {
        setState(() => _error = 'This video could not be opened.');
      }
    }
  }

  Future<void> _loadWindows(String html) async {
    var server = _server;
    if (server == null) {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      _origin = 'http://127.0.0.1:${server.port}';
      server.listen((request) async {
        request.response.headers.contentType = ContentType.html;
        request.response.write(
          youtubePlayerHtml(
            videoId: widget.videoId,
            playing: widget.playing,
            startMs: widget.positionMs,
            controls: widget.controls,
            origin: _origin,
          ),
        );
        await request.response.close();
      });
    }
    await _windows.loadUrl(_origin);
  }

  void _onMessage(Object? raw) {
    final event = YoutubeEvent.parse(raw is Map ? raw : raw?.toString());
    if (event == null) return;
    if (event.ready) {
      _pageReady = true;
      if (widget.sync) apply(widget.playing, widget.positionMs);
    }
    widget.onEvent(event);
  }

  /// Asks the page for the current time and play state.
  Future<void> poll() => _run('window.AlphaPoll && AlphaPoll()');

  Future<void> apply(bool playing, int positionMs) {
    if (!_pageReady || _loaded != widget.videoId) return Future.value();
    final seconds = (positionMs / 1000).toStringAsFixed(2);
    return _run(
      'window.AlphaApply && AlphaApply(${playing ? 'true' : 'false'}, $seconds)',
    );
  }

  Future<void> _run(String script) async {
    try {
      if (_isWindows) {
        if (_windowsReady) await _windows.executeScript(script);
      } else {
        await _mac?.runJavaScript(script);
      }
    } on Object catch (error) {
      debugPrint('YouTube player command failed: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Text(
          _error!,
          style: AlphaType.body(14, color: AlphaColors.mist),
        ),
      );
    }
    if (_isWindows) {
      if (!_windowsReady) {
        return const Center(
          child: CircularProgressIndicator(color: AlphaColors.white),
        );
      }
      return Webview(_windows);
    }
    final controller = _mac;
    if (controller == null) {
      return const Center(
        child: CircularProgressIndicator(color: AlphaColors.white),
      );
    }
    return WebViewWidget(controller: controller);
  }
}

String youtubePlayerHtml({
  required String videoId,
  required bool playing,
  required int startMs,
  required bool controls,
  String origin = youtubePlayerOrigin,
}) {
  final id = jsonEncode(videoId);
  final start = (startMs / 1000).floor();
  final pageOrigin = jsonEncode(origin);
  return '''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="referrer" content="strict-origin-when-cross-origin">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
  html, body, #player { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
</style>
</head>
<body>
<div id="player"></div>
<script>
  function send(data) {
    var text = JSON.stringify(data);
    if (window.AlphaVideo && AlphaVideo.postMessage) AlphaVideo.postMessage(text);
    else if (window.chrome && chrome.webview) chrome.webview.postMessage(data);
  }
  var player;
  function onYouTubeIframeAPIReady() {
    player = new YT.Player('player', {
      width: '100%',
      height: '100%',
      videoId: $id,
      playerVars: {
        autoplay: ${playing ? 1 : 0},
        start: $start,
        rel: 0,
        modestbranding: 1,
        playsinline: 1,
        controls: ${controls ? 1 : 0},
        fs: 0,
        disablekb: 1,
        iv_load_policy: 3,
        origin: $pageOrigin
      },
      events: {
        onReady: function (e) {
          send({ type: 'ready', duration: e.target.getDuration() || 0, time: e.target.getCurrentTime() || 0 });
        },
        onStateChange: function (e) {
          send({ type: 'state', state: e.data, time: player.getCurrentTime() || 0, duration: player.getDuration() || 0 });
        },
        onError: function (e) {
          send({ type: 'error', code: e.data });
        }
      }
    });
  }
  window.AlphaApply = function (playing, seconds) {
    if (!player || !player.seekTo) return;
    var now = player.getCurrentTime() || 0;
    if (Math.abs(now - seconds) > 1.25) player.seekTo(seconds, true);
    if (playing) player.playVideo(); else player.pauseVideo();
  };
  window.AlphaPoll = function () {
    if (!player || !player.getCurrentTime) return;
    send({
      type: 'tick',
      state: player.getPlayerState(),
      time: player.getCurrentTime() || 0,
      duration: player.getDuration() || 0
    });
  };
</script>
<script src="https://www.youtube.com/iframe_api"></script>
</body>
</html>
''';
}
