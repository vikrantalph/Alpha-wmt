import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Prefix of a notification or activity link to a task manager chat.
const taskChatRef = 'taskchat:';

/// Title of the notification sent when someone is mentioned there.
const taskChatTitle = 'Mention in task chat';

/// Holds the task manager chat a tapped notification asked to open.
/// Only the Mac and Windows software follows these links.
abstract final class TaskChatLink {
  static const _channel = MethodChannel('alpha_wmt/notification_tap');

  /// The link waiting to be opened.
  static final pending = ValueNotifier<String?>(null);

  /// Finds the link for a push that arrived without one.
  static Future<String?> Function(String body)? resolve;

  /// The chat on screen now, so it is not opened twice.
  static String? showing;

  static bool get supported =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows;

  static bool matches(String? link) =>
      link != null &&
      link.startsWith(taskChatRef) &&
      link.length > taskChatRef.length;

  static void open(String? link) {
    if (!supported || !matches(link)) return;
    pending.value = link;
  }

  /// Every local notifications setup must pass this, because the plugin
  /// keeps only the latest callback.
  static void onLocalTap(NotificationResponse response) =>
      open(response.payload);

  static String? _unresolved;

  static Future<void> onPushTap({
    String? link,
    String title = '',
    String body = '',
  }) async {
    if (!supported) return;
    if (matches(link)) return open(link);
    if (title.trim() != taskChatTitle || body.trim().isEmpty) return;
    final find = resolve;
    if (find == null) {
      _unresolved = body.trim();
      return;
    }
    open(await find(body.trim()));
  }

  /// Starts following taps once someone is signed in.
  static Future<void> start(Future<String?> Function(String body) find) async {
    if (!supported) return;
    resolve = find;
    final body = _unresolved;
    _unresolved = null;
    if (body != null) open(await find(body));
    await listen();
  }

  static void stop() {
    resolve = null;
    pending.value = null;
  }

  /// The Mac app owns notification taps and hands them over here.
  static Future<void> listen() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'tapped') await _fromMac(call.arguments);
    });
    try {
      await _fromMac(await _channel.invokeMethod<Object?>('take'));
    } on MissingPluginException {
      // An older native build has no channel.
    }
  }

  static Future<void> _fromMac(Object? tap) async {
    if (tap is! Map) return;
    await onPushTap(
      link: tap['link']?.toString(),
      title: tap['title']?.toString() ?? '',
      body: tap['body']?.toString() ?? '',
    );
  }
}
