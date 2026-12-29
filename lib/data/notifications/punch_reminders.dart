import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../app_const.dart';
import 'notify_prefs.dart';
import 'task_chat_link.dart';

class PunchReminders {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static const _icon = 'ic_stat_punch';
  static const _channelId = 'punch_gentle';
  static const _channelName = 'Punch';
  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: 'A quiet reminder to punch in or punch out.',
      icon: _icon,
      largeIcon: DrawableResourceAndroidBitmap('ic_notification_logo'),
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      playSound: true,
      enableVibration: false,
    ),
    iOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBanner: true,
      presentList: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.active,
    ),
  );

  static Future<void> _queue = Future<void>.value();

  /// [openToday] is true when this person punched in today and has not punched out.
  /// Punch-out reminders are skipped when there is no punch-in, and on Saturday and Sunday.
  /// Admins get no scheduled reminders.
  static Future<void> schedule({
    required bool admin,
    required bool openToday,
    DateTime? punchedIn,
  }) {
    return _run(() async {
      if (!await _ready()) return;
      try {
        if (admin || !await NotifyPrefs.notificationsOn()) {
          await _cancelAll();
          return;
        }
        await _plugin.cancel(id: 99);
        await _cancelPunchOut();
        final mode = await _alarmMode();
        if (mode == null) return;
        await _scheduleWeek(
          mode: mode,
          hour: AppConst.punchInHour,
          minute: AppConst.punchInMinute,
          title: 'Punch in',
          body: 'Please punch in.',
          idOffset: 0,
          skipWeekday: _earlyWeekday(
            punchedIn,
            AppConst.punchInHour,
            AppConst.punchInMinute,
          ),
        );
        if (punchedIn == null || !openToday || !_isWeekday(DateTime.now())) {
          return;
        }
        await _scheduleGentlePunchOut(mode);
        await _scheduleOpenPunchOut(mode);
      } on Object catch (error, stack) {
        debugPrint('Punch reminders were not scheduled: $error\n$stack');
      }
    });
  }

  /// Drops every scheduled punch reminder. Used when nobody is signed in.
  static Future<void> clear() {
    return _run(() async {
      if (!await _ready()) return;
      try {
        await _cancelAll();
      } on Object catch (error, stack) {
        debugPrint('Punch reminders were not cleared: $error\n$stack');
      }
    });
  }

  static Future<T> _run<T>(Future<T> Function() body) {
    final result = _queue.then((_) => body());
    _queue = result.then((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  static const _gentlePunchOutId = 20;
  static const _punchOutBase = 40;
  static const _punchOutCount = 24;

  static Future<bool> _ready() async {
    try {
      await _useLocalZone();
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
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: TaskChatLink.onLocalTap,
      );
      return true;
    } on Object catch (error, stack) {
      debugPrint('Punch reminders were not scheduled: $error\n$stack');
      return false;
    }
  }

  static Future<AndroidScheduleMode?> _alarmMode() async {
    if (!await _allowed()) return null;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final exact = await android?.canScheduleExactNotifications() ?? false;
    if (!exact) await android?.requestExactAlarmsPermission();
    final allowed = await android?.canScheduleExactNotifications() ?? false;
    return allowed
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  static Future<void> _cancelAll() async {
    for (var weekday = DateTime.monday; weekday <= DateTime.friday; weekday++) {
      await _plugin.cancel(id: weekday);
      await _plugin.cancel(id: 10 + weekday);
    }
    await _cancelPunchOut();
    await _plugin.cancel(id: 99);
  }

  static Future<void> _cancelPunchOut() async {
    for (var weekday = DateTime.monday; weekday <= DateTime.friday; weekday++) {
      await _plugin.cancel(id: 10 + weekday);
    }
    await _plugin.cancel(id: _gentlePunchOutId);
    for (var index = 0; index < _punchOutCount; index++) {
      await _plugin.cancel(id: _punchOutBase + index);
    }
  }

  /// Quiet reminder 10 minutes after company end, only while still punched in.
  static Future<void> _scheduleGentlePunchOut(AndroidScheduleMode mode) async {
    final now = tz.TZDateTime.now(tz.local);
    if (!_isWeekday(now)) return;
    final when = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      AppConst.punchOutHour,
      AppConst.punchOutMinute,
    );
    final cutoff = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      23,
      59,
    );
    if (!when.isAfter(now) || when.isAfter(cutoff) || !_isWeekday(when)) {
      return;
    }
    await _plugin.zonedSchedule(
      id: _gentlePunchOutId,
      title: 'Punch out',
      body: 'Please punch out.',
      scheduledDate: when,
      notificationDetails: _details,
      androidScheduleMode: mode,
    );
  }

  static bool _isWeekday(DateTime day) {
    return day.weekday >= DateTime.monday && day.weekday <= DateTime.friday;
  }

  /// One reminder an hour after company end, then every hour through 11:59 PM.
  /// Weekends are skipped. Nothing is left pending after 11:59 PM.
  static Future<void> _scheduleOpenPunchOut(AndroidScheduleMode mode) async {
    final now = tz.TZDateTime.now(tz.local);
    if (!_isWeekday(now)) return;
    final end = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      AppConst.companyEndHour,
      AppConst.companyEndMinute,
    ).add(const Duration(hours: 1));
    final cutoff = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      23,
      59,
    );
    var slot = end;
    var index = 0;
    while (index < _punchOutCount &&
        slot.year == now.year &&
        slot.month == now.month &&
        slot.day == now.day &&
        _isWeekday(slot) &&
        !slot.isAfter(cutoff)) {
      if (slot.isAfter(now)) {
        await _plugin.zonedSchedule(
          id: _punchOutBase + index,
          title: 'Punch out',
          body: 'Please punch out when you can.',
          scheduledDate: slot,
          notificationDetails: _details,
          androidScheduleMode: mode,
        );
      }
      index++;
      slot = slot.add(const Duration(hours: 1));
    }
  }

  /// Weekday whose reminder should wait until next week, when [at] is today
  /// and earlier than the reminder.
  static int? _earlyWeekday(DateTime? at, int hour, int minute) {
    if (at == null) return null;
    final now = DateTime.now();
    final sameDay =
        at.year == now.year && at.month == now.month && at.day == now.day;
    if (!sameDay) return null;
    if (at.weekday < DateTime.monday || at.weekday > DateTime.friday) {
      return null;
    }
    final reminder = DateTime(at.year, at.month, at.day, hour, minute);
    if (!at.isBefore(reminder)) return null;
    return at.weekday;
  }

  static Future<bool> _allowed() async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      final granted = await android.requestNotificationsPermission();
      return granted ?? true;
    }
    final apple = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (apple != null) {
      final granted = await apple.requestPermissions(
        alert: true,
        badge: true,
        sound: true,
      );
      return granted ?? false;
    }
    return false;
  }

  static Future<void> _useLocalZone() async {
    tzdata.initializeTimeZones();
    try {
      final local = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(local.identifier));
    } on Object {
      tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
    }
  }

  static Future<void> _scheduleWeek({
    required AndroidScheduleMode mode,
    required int hour,
    required int minute,
    required String title,
    required String body,
    required int idOffset,
    int? skipWeekday,
  }) async {
    for (var weekday = DateTime.monday; weekday <= DateTime.friday; weekday++) {
      final when = _next(
        weekday,
        hour,
        minute,
        skipToday: weekday == skipWeekday,
      );
      if (!_isWeekday(when)) continue;
      await _plugin.zonedSchedule(
        id: idOffset + weekday,
        title: title,
        body: body,
        scheduledDate: when,
        notificationDetails: _details,
        androidScheduleMode: mode,
        matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
      );
    }
  }

  static tz.TZDateTime _next(
    int weekday,
    int hour,
    int minute, {
    bool skipToday = false,
  }) {
    final now = tz.TZDateTime.now(tz.local);
    var day = tz.TZDateTime(tz.local, now.year, now.month, now.day);
    if (skipToday) day = day.add(const Duration(days: 1));
    var scheduled = tz.TZDateTime(
      tz.local,
      day.year,
      day.month,
      day.day,
      hour,
      minute,
    );
    while (scheduled.weekday != weekday || !scheduled.isAfter(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }
    return scheduled;
  }
}
