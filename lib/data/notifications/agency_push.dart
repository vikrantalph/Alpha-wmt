import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/studio_api.dart';
import '../firestore/user_directory.dart';
import '../local/session_store.dart';
import 'notify_prefs.dart';
import 'studio_alerts.dart';
import 'task_chat_link.dart';

const _channelId = 'agency_messages';
const _icon = 'ic_stat_punch';
const _sentKey = 'fcm_sent';
final _messageDetails = NotificationDetails(
  android: AndroidNotificationDetails(
    _channelId,
    'Messages',
    channelDescription: 'Messages from The Alpha Agency.',
    icon: _icon,
    largeIcon: DrawableResourceAndroidBitmap('ic_notification_logo'),
    importance: Importance.high,
    priority: Priority.high,
  ),
  iOS: DarwinNotificationDetails(
    presentAlert: true,
    presentBanner: true,
    presentList: true,
    presentSound: true,
  ),
  macOS: DarwinNotificationDetails(
    presentAlert: true,
    presentBanner: true,
    presentList: true,
    presentSound: true,
  ),
  windows: WindowsNotificationDetails(
    images: [
      WindowsImage(
        WindowsImage.getAssetUri('assets/branding/app_icon.png'),
        altText: 'The Alpha Agency',
        placement: WindowsImagePlacement.appLogoOverride,
      ),
    ],
  ),
);

final FlutterLocalNotificationsPlugin _notifications =
    FlutterLocalNotificationsPlugin();
final StudioApi _api = StudioApi();
final SessionStore _store = SessionStore();

bool _prepared = false;
bool _permissionPrompted = false;

/// Data-only messages still need a tray item after the process is gone.
/// Notification messages are already shown by the system in that state.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  // Apple shows a notification payload itself when the app is in the
  // background. A second local alert would duplicate that banner.
  if (message.notification != null) return;
  await AgencyPush.show(message);
}

class AgencyPush {
  static Future<void> start() async {
    await _prepare();
    // macOS asks the running app before it shows a banner. The Mac app
    // presents that banner itself. Phones keep the system banner off in
    // the foreground, because the phone posts its own local alert.
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    await FirebaseMessaging.instance
        .setForegroundNotificationPresentationOptions(
          alert: mac,
          badge: true,
          sound: mac,
        );
    FirebaseMessaging.onMessage.listen((message) {
      final kind =
          message.data['kind']?.toString() ??
          message.data['type']?.toString() ??
          '';
      // Phones have no chat listener, so a foreground chat, admin, or punch
      // push is shown here. Software keeps the local listeners and only shows
      // the push when that local path is not running yet.
      if (_desktop && _localAlertCovers(kind)) return;
      show(message);
    });
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      debugPrint('Opened a background push ${message.messageId}');
      _followPush(message);
    });
    final killed = await FirebaseMessaging.instance.getInitialMessage();
    if (killed != null) {
      debugPrint('Opened a killed-state push ${killed.messageId}');
      _followPush(killed);
    }
    _tokenRefresh().listen(publish);
    // Apple has no APNS token until permission is granted. Reading it here
    // throws apns-token-not-set. askPermission publishes once that is allowed.
    if (_apple) return;
    await publish(await _deviceToken());
  }

  /// Checks notification permission at startup and asks only when it is off.
  static Future<void> askPermission() async {
    try {
      await _prepare();
      if (await _notificationsAllowed()) {
        if (_apple) await _publishWhenReady();
        return;
      }
      if (_permissionPrompted) return;
      _permissionPrompted = true;
      try {
        await _requestNotifications();
      } on Object {
        _permissionPrompted = false;
        rethrow;
      }
      if (_apple && await _notificationsAllowed()) {
        await _publishWhenReady();
      }
    } on Object catch (error) {
      if (_pushUnavailable(error)) return;
      debugPrint('Notification permission was not requested: $error');
    }
  }

  static Future<String?> currentToken() {
    return _deviceToken();
  }

  /// Reads the current token again and saves it.
  /// Windows and macOS save `fcm_token_software`. Phones save `fcm_token`.
  /// Returns false when this device has no token to save.
  static Future<bool> refreshToken() async {
    final fcm = await _deviceToken();
    if (fcm == null || fcm.isEmpty) return false;
    final account = await _store.readLogin();
    if (account == null) return false;
    final software =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows;
    try {
      await UserDirectory.saveFcmToken(
        employeeId: account.employeeId,
        token: fcm,
        software: software,
      );
      final sent = await _api.refreshFcm(
        token: account.token,
        employeeId: account.employeeId,
        fcmToken: fcm,
        software: software,
      );
      if (!software && sent) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_sentKey, '${account.employeeId}|$fcm');
      }
      return true;
    } on Object catch (error, stack) {
      debugPrint('FCM token was not refreshed: $error\n$stack');
      return false;
    }
  }

  /// Waits for the Apple push token when needed, then saves it.
  static Future<void> publishWhenReady() async {
    if (_apple) {
      await _publishWhenReady();
      return;
    }
    await publish();
  }

  static Future<void> publish([String? token]) async {
    try {
      final fcm = token ?? await _deviceToken();
      if (fcm == null || fcm.isEmpty) return;
      final account = await _store.readLogin();
      if (account == null) return;
      final software =
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows;
      await UserDirectory.saveFcmToken(
        employeeId: account.employeeId,
        token: fcm,
        software: software,
      );
      // The studio API keeps the phone token. A desktop token stays in
      // the user collection under fcm_token_software.
      if (software) return;
      final prefs = await SharedPreferences.getInstance();
      final stamp = '${account.employeeId}|$fcm';
      if (prefs.getString(_sentKey) == stamp) return;
      final sent = await _api.refreshFcm(
        token: account.token,
        employeeId: account.employeeId,
        fcmToken: fcm,
      );
      if (!sent) {
        debugPrint('FCM token was not accepted.');
        return;
      }
      await prefs.setString(_sentKey, stamp);
    } on Object catch (error, stack) {
      debugPrint('FCM token was not sent: $error\n$stack');
    }
  }

  static Future<void> forget() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sentKey);
  }

  static Future<void> showText({
    required String title,
    required String body,
    String kind = '',
    String link = '',
  }) async {
    if (body.isEmpty) return;
    if (!await NotifyPrefs.allows(kind: kind)) return;
    await _prepare();
    final raw = '$title|$body';
    await _notifications.show(
      id: (raw.hashCode & 0x7fffffff) % 100000 + 1000,
      title: title,
      body: body,
      notificationDetails: _messageDetails,
      payload: link.isEmpty ? null : link,
    );
  }

  static Future<void> show(RemoteMessage message) async {
    final title =
        message.notification?.title ?? message.data['title']?.toString();
    final body =
        message.notification?.body ??
        message.data['body']?.toString() ??
        message.data['message']?.toString();
    final heading = (title == null || title.isEmpty)
        ? 'The Alpha Agency'
        : title;
    final text = body ?? '';
    if (text.isEmpty && title == null) return;
    final kind =
        message.data['kind']?.toString() ??
        message.data['type']?.toString() ??
        '';
    final link = message.data['room_id']?.toString() ?? '';
    if (!await NotifyPrefs.allows(kind: kind)) return;
    await _prepare();
    final raw = message.messageId ?? '${message.hashCode}';
    await _notifications.show(
      id: (raw.hashCode & 0x7fffffff) % 100000 + 1000,
      title: heading,
      body: text.isEmpty ? null : text,
      notificationDetails: _messageDetails,
      payload: TaskChatLink.matches(link) ? link : null,
    );
  }
}

void _followPush(RemoteMessage message) {
  TaskChatLink.onPushTap(
    link: message.data['room_id']?.toString(),
    title:
        message.notification?.title ??
        message.data['title']?.toString() ??
        '',
    body: message.notification?.body ?? message.data['body']?.toString() ?? '',
  );
}

bool get _apple =>
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.macOS;

bool get _desktop =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.windows;

bool _localAlertCovers(String kind) {
  final value = kind.trim().toLowerCase();
  if (value == 'chat') return StudioAlerts.chatReady;
  if (value == 'admin_alert' || value == 'punch') {
    return StudioAlerts.adminWatching;
  }
  return false;
}

bool _pushUnavailable(Object error) {
  final text = error.toString().toLowerCase();
  return text.contains('apns-token-not-set') ||
      text.contains('notifications are not allowed') ||
      text.contains('not allowed for this application');
}

Future<bool> _notificationsAllowed() async {
  final android = _notifications
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  if (android != null) {
    return await android.areNotificationsEnabled() ?? false;
  }
  final mac = _notifications
      .resolvePlatformSpecificImplementation<
        MacOSFlutterLocalNotificationsPlugin
      >();
  if (mac != null) {
    final status = await mac.checkPermissions();
    return status?.isEnabled ?? false;
  }
  final ios = _notifications
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();
  if (ios != null) {
    final status = await ios.checkPermissions();
    return status?.isEnabled ?? false;
  }
  return true;
}

Future<void> _requestNotifications() async {
  final android = _notifications
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  if (android != null) {
    await android.requestNotificationsPermission();
    return;
  }
  final mac = _notifications
      .resolvePlatformSpecificImplementation<
        MacOSFlutterLocalNotificationsPlugin
      >();
  if (mac != null) {
    await mac.requestPermissions(alert: true, badge: true, sound: true);
    await _requestApplePush();
    return;
  }
  final ios = _notifications
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();
  if (ios != null) {
    await ios.requestPermissions(alert: true, badge: true, sound: true);
    await _requestApplePush();
  }
}

Future<void> _requestApplePush() async {
  try {
    final current = await FirebaseMessaging.instance.getNotificationSettings();
    final allowed =
        current.authorizationStatus == AuthorizationStatus.authorized ||
        current.authorizationStatus == AuthorizationStatus.provisional;
    if (allowed || current.authorizationStatus == AuthorizationStatus.denied) {
      return;
    }
    await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
  } on Object catch (error) {
    if (_pushUnavailable(error)) return;
    debugPrint('Notification permission was not requested: $error');
  }
}

/// The studio API stores the device token. Installation ids are a different target.
/// A missing APNS token, or notifications blocked by the system, is not a failure.
Future<String?> _deviceToken() async {
  try {
    if (_apple) {
      final apns = await FirebaseMessaging.instance.getAPNSToken();
      if (apns == null || apns.isEmpty) return null;
    }
    // ignore: deprecated_member_use
    return await FirebaseMessaging.instance.getToken();
  } on Object catch (error) {
    if (_pushUnavailable(error)) return null;
    debugPrint('FCM token was not read: $error');
    return null;
  }
}

Future<void> _publishWhenReady() async {
  for (var attempt = 0; attempt < 20; attempt++) {
    final token = await _deviceToken();
    if (token != null && token.isNotEmpty) {
      await AgencyPush.publish(token);
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}

Stream<String> _tokenRefresh() {
  // ignore: deprecated_member_use
  return FirebaseMessaging.instance.onTokenRefresh;
}

Future<void> _prepare() async {
  if (_prepared) return;
  const settings = InitializationSettings(
    android: AndroidInitializationSettings(_icon),
    iOS: DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    ),
    macOS: DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    ),
    windows: WindowsInitializationSettings(
      appName: 'The Alpha Agency',
      appUserModelId: 'TheAlphaAgency.WMT',
      guid: '7C95329A-3E1B-4C0A-9F82-7E62039C8194',
    ),
  );
  await _notifications.initialize(
    settings: settings,
    onDidReceiveNotificationResponse: TaskChatLink.onLocalTap,
  );
  await _notifications
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          'Messages',
          description: 'Messages from The Alpha Agency.',
          importance: Importance.high,
        ),
      );
  _prepared = true;
}
