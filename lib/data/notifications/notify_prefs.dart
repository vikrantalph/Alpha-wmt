import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../firestore/user_directory.dart';

/// Phone notification choices for the signed-in person.
/// Missing values stay on, so existing users keep receiving alerts.
class NotifyPrefs {
  static const _notifyKey = 'notify_enabled';
  static const _messageKey = 'notify_messages';

  static Future<bool> notificationsOn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_notifyKey) ?? true;
  }

  static Future<bool> messagesOn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_messageKey) ?? true;
  }

  /// False when this person turned notifications off, or turned messages off
  /// and [kind] is a chat message on the phone. Software still shows chat.
  static Future<bool> allows({String kind = ''}) async {
    if (!await notificationsOn()) return false;
    final desktop =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows;
    if (!desktop &&
        kind.trim().toLowerCase() == 'chat' &&
        !await messagesOn()) {
      return false;
    }
    return true;
  }

  static Future<void> load(String employeeId) async {
    final remote = await UserDirectory.readNotifyPrefs(employeeId);
    if (remote == null) return;
    await _saveLocal(
      notifications: remote.notifications,
      messages: remote.messages,
    );
  }

  static Future<bool> save({
    required String employeeId,
    required bool notifications,
    required bool messages,
  }) async {
    await _saveLocal(notifications: notifications, messages: messages);
    return UserDirectory.saveNotifyPrefs(
      employeeId: employeeId,
      notifications: notifications,
      messages: messages,
    );
  }

  static Future<void> _saveLocal({
    required bool notifications,
    required bool messages,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_notifyKey, notifications);
    await prefs.setBool(_messageKey, messages);
  }
}
