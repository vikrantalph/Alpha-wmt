import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// A Mac in the background already shows the system push. A local banner
/// on top of that would repeat the same alert. Windows has no push, so it
/// still posts a local banner while the app is running.
bool showLocalDesktopAlert() {
  if (defaultTargetPlatform != TargetPlatform.macOS) return true;
  return appInFront();
}

/// Chat alerts are posted by the running app only while it is on screen.
/// A background phone or Mac already receives the system push.
bool showLocalChatAlert() {
  if (defaultTargetPlatform == TargetPlatform.windows) return true;
  return appInFront();
}

bool appInFront() {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;
}

/// Local banners are for alerts that arrive after the app has caught up.
/// Opening a Firebase notification, or opening the app, must not post that
/// same alert again.
bool announceLiveAlert({required bool caughtUp}) => caughtUp;
