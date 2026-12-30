import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'local_alert.dart';
import 'notify_prefs.dart';
import 'push_link.dart';

class ChatAlerts {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static var _ready = false;

  static final _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'agency_messages',
      'Messages',
      channelDescription: 'Messages from The Alpha Agency.',
      icon: 'ic_stat_punch',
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
  static int _nextId = 2400;

  static Future<void> show({
    required String title,
    required String body,
    String roomId = '',
  }) async {
    try {
      if (!showLocalChatAlert()) return;
      if (!await NotifyPrefs.allows(kind: 'chat')) return;
      if (!_ready) {
        await _plugin.initialize(
          onDidReceiveNotificationResponse: PushLink.onLocalTap,
          settings: const InitializationSettings(
            android: AndroidInitializationSettings('ic_stat_punch'),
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
          ),
        );
        final mac = _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >();
        await mac?.requestPermissions(alert: true, badge: true, sound: true);
        _ready = true;
      }
      await _plugin.show(
        id: _nextId++,
        title: title,
        body: body,
        notificationDetails: _details,
        payload: pushPayload(kind: 'chat', roomId: roomId),
      );
    } on Object catch (error, stack) {
      debugPrint('Chat notification was not shown: $error\n$stack');
    }
  }
}
