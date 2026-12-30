import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Reloads the screen that is open. Views register while they are mounted.
class ViewRefresh {
  static final _views = <Object, Future<void> Function()>{};
  static Future<void> Function()? _app;
  static var _busy = false;

  static void bindApp(Future<void> Function() refresh) => _app = refresh;

  static void unbindApp() => _app = null;

  static void bind(Object view, Future<void> Function() refresh) {
    _views[view] = refresh;
  }

  static void unbind(Object view) => _views.remove(view);

  /// Reloads app data and every mounted screen.
  static Future<void> run() async {
    if (_busy) return;
    _busy = true;
    try {
      final app = _app;
      if (app != null) await app();
      final views = [..._views.values];
      for (final refresh in views) {
        await refresh();
      }
    } finally {
      _busy = false;
    }
  }

  @visibleForTesting
  static void reset() {
    _views.clear();
    _app = null;
    _busy = false;
  }
}

/// Cmd+R on a Mac, Ctrl+R on Windows. Other platforms ignore the keys.
bool isRefreshShortcut(KeyEvent event) {
  if (event is! KeyDownEvent) return false;
  if (event.logicalKey != LogicalKeyboardKey.keyR) return false;
  final keys = HardwareKeyboard.instance;
  if (keys.isShiftPressed || keys.isAltPressed) return false;
  return switch (defaultTargetPlatform) {
    TargetPlatform.macOS => keys.isMetaPressed && !keys.isControlPressed,
    TargetPlatform.windows => keys.isControlPressed && !keys.isMetaPressed,
    _ => false,
  };
}

/// Catches the refresh shortcut even while a text field is focused.
class RefreshShortcuts extends StatefulWidget {
  const RefreshShortcuts({super.key, required this.child});

  final Widget child;

  @override
  State<RefreshShortcuts> createState() => _RefreshShortcutsState();
}

class _RefreshShortcutsState extends State<RefreshShortcuts> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (!isRefreshShortcut(event)) return false;
    ViewRefresh.run();
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Registers [reloadView] for as long as this state is mounted.
mixin ReloadOnRefresh<T extends StatefulWidget> on State<T> {
  Future<void> reloadView();

  @override
  void initState() {
    super.initState();
    ViewRefresh.bind(this, _reloadMounted);
  }

  Future<void> _reloadMounted() async {
    if (!mounted) return;
    await reloadView();
  }

  @override
  void dispose() {
    ViewRefresh.unbind(this);
    super.dispose();
  }
}
