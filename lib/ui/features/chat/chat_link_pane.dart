import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../core/alpha_theme.dart';

/// Lets a link in a message ask the chat to show it beside the conversation.
class ChatLinkScope extends InheritedWidget {
  const ChatLinkScope({super.key, required this.open, required super.child});

  final ValueChanged<String> open;

  static ChatLinkScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatLinkScope>();

  @override
  bool updateShouldNotify(ChatLinkScope oldWidget) => open != oldWidget.open;
}

/// A side panel, styled like the thread panel, that shows a web page in the app.
class ChatLinkPane extends StatefulWidget {
  const ChatLinkPane({super.key, required this.url, required this.onClose});

  final String url;
  final VoidCallback onClose;

  @override
  State<ChatLinkPane> createState() => _ChatLinkPaneState();
}

class _ChatLinkPaneState extends State<ChatLinkPane> {
  WebViewController? _controller;
  final WebviewController _windows = WebviewController();
  bool _windowsReady = false;
  bool _loading = true;
  String? _error;
  String _address = '';

  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    _address = widget.url;
    _start();
  }

  @override
  void didUpdateWidget(ChatLinkPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _address = widget.url;
      _load(widget.url);
    }
  }

  @override
  void dispose() {
    if (_isWindows) _windows.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      if (_isWindows) {
        await _windows.initialize();
        _windows.url.listen((url) {
          if (mounted) setState(() => _address = url);
        });
        _windows.loadingState.listen((state) {
          if (!mounted) return;
          setState(() => _loading = state == LoadingState.loading);
        });
        await _windows.loadUrl(widget.url);
        if (mounted) setState(() => _windowsReady = true);
        return;
      }
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      // macOS does not support changing the web view background.
      if (defaultTargetPlatform != TargetPlatform.macOS) {
        await controller.setBackgroundColor(AlphaColors.black);
      }
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (!mounted) return;
            setState(() {
              _loading = true;
              _error = null;
              _address = url;
            });
          },
          onPageFinished: (url) {
            if (!mounted) return;
            setState(() {
              _loading = false;
              _address = url;
            });
          },
          onWebResourceError: (error) {
            debugPrint(
              'Link page error ${error.errorCode}: ${error.description}',
            );
            // Cancelled loads and interrupted redirects are not failures.
            if (error.errorCode == -999 || error.errorCode == 102) return;
            if (!mounted || error.isForMainFrame == false) return;
            setState(() {
              _loading = false;
              _error = 'This page could not be opened.';
            });
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            final scheme = uri?.scheme.toLowerCase();
            if (scheme == 'http' || scheme == 'https' || scheme == 'about') {
              return NavigationDecision.navigate;
            }
            if (uri != null) {
              launchUrl(uri, mode: LaunchMode.externalApplication);
            }
            return NavigationDecision.prevent;
          },
        ),
      );
      _controller = controller;
      await controller.loadRequest(Uri.parse(widget.url));
      if (mounted) setState(() {});
    } on Object catch (error) {
      debugPrint('Link was not opened in the app: $error');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'This page could not be opened.';
        });
      }
    }
  }

  Future<void> _load(String url) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_isWindows) {
        if (_windowsReady) await _windows.loadUrl(url);
      } else {
        await _controller?.loadRequest(Uri.parse(url));
      }
    } on Object catch (error) {
      debugPrint('Link was not opened in the app: $error');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'This page could not be opened.';
        });
      }
    }
  }

  Future<void> _back() async {
    if (_isWindows) {
      if (_windowsReady) await _windows.goBack();
      return;
    }
    final controller = _controller;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
    }
  }

  Future<void> _external() async {
    final uri = Uri.tryParse(_address.isEmpty ? widget.url : _address);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  String get _title {
    final host = Uri.tryParse(_address)?.host ?? '';
    return host.isEmpty ? 'Link' : host;
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AlphaColors.black,
      child: Column(
        children: [
          Container(
            height: 60,
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AlphaColors.line)),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Back',
                  onPressed: _back,
                  icon: const Icon(Icons.arrow_back, color: AlphaColors.white),
                ),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(17, weight: FontWeight.w800),
                      ),
                      Text(
                        _address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(12, color: AlphaColors.mute),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Open in browser',
                  onPressed: _external,
                  icon: const Icon(
                    Icons.open_in_new,
                    color: AlphaColors.white,
                    size: 20,
                  ),
                ),
                IconButton(
                  tooltip: 'Close link',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close, color: AlphaColors.white),
                ),
              ],
            ),
          ),
          if (_loading)
            const LinearProgressIndicator(
              minHeight: 2,
              color: AlphaColors.white,
              backgroundColor: AlphaColors.line,
            ),
          Expanded(child: _page()),
        ],
      ),
    );
  }

  Widget _page() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: AlphaType.body(14, color: AlphaColors.mist),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: _external,
                child: Text(
                  'OPEN IN BROWSER',
                  style: AlphaType.mark(12, tracking: 1.2),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_isWindows) {
      if (!_windowsReady) return const SizedBox.shrink();
      return Webview(_windows);
    }
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return WebViewWidget(controller: controller);
  }
}
