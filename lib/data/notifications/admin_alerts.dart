import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app_const.dart';
import '../../ui/core/format.dart';
import '../api/studio_api.dart';
import '../firestore/app_const_directory.dart';
import 'agency_push.dart';
import 'local_alert.dart';
import 'studio_alerts.dart';

class AdminAlerts {
  static const _seenKey = 'admin_alert_seen';
  static final _alerts = FirebaseFirestore.instance.collection('admin_alert');
  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _watch;
  static String _employee = '';
  static var _primed = false;

  static bool get watching => _watch != null;

  /// Tells admins when someone punches in.
  static Future<void> punchIn({
    required StaffAccount account,
    required DateTime at,
  }) async {
    final name = account.name.trim().isEmpty
        ? account.employeeId.trim()
        : account.name.trim();
    if (name.isEmpty) return;
    if (AppConst.adminIds.isEmpty) {
      await AppConstDirectory.ensure();
    }
    if (AppConst.adminIds.isEmpty) return;
    final body = '$name punched in at ${formatHm(at)}.';
    try {
      await _publish(
        title: 'Punch in',
        body: body,
        employeeId: account.employeeId,
      );
    } on Object catch (error, stack) {
      debugPrint('Admin punch alert was not sent: $error\n$stack');
    }
  }

  /// Shows new alerts on this phone when the signed-in person is an admin.
  static Future<void> watch(String employeeId) async {
    final id = employeeId.trim();
    if (_watch != null && _employee == id.toUpperCase()) return;
    await stop();
    if (!AppConst.isAdmin(id)) return;
    _employee = id.toUpperCase();
    final prefs = await SharedPreferences.getInstance();
    var seen = prefs.getString(_seenKey) ?? '';
    if (seen.isEmpty) {
      seen = DateTime.now()
          .subtract(const Duration(minutes: 1))
          .toIso8601String();
      await prefs.setString(_seenKey, seen);
    }
    _primed = false;
    _watch = _alerts
        .orderBy('sent_at')
        .limitToLast(20)
        .snapshots()
        .listen(
          (snap) async {
            if (!announceLiveAlert(caughtUp: _primed)) {
              for (final change in snap.docChanges) {
                if (change.type == DocumentChangeType.removed) continue;
                final data = change.doc.data();
                if (data == null) continue;
                final sentAt = data['sent_at']?.toString() ?? '';
                if (sentAt.isEmpty || sentAt.compareTo(seen) <= 0) continue;
                seen = sentAt;
              }
              await prefs.setString(_seenKey, seen);
              _primed = true;
              StudioAlerts.adminWatching = true;
              return;
            }
            for (final change in snap.docChanges) {
              if (change.type == DocumentChangeType.removed) continue;
              final data = change.doc.data();
              if (data == null) continue;
              final sentAt = data['sent_at']?.toString() ?? '';
              if (sentAt.isEmpty || sentAt.compareTo(seen) <= 0) continue;
              final from =
                  data['from_employee_id']?.toString().toUpperCase() ?? '';
              seen = sentAt;
              await prefs.setString(_seenKey, seen);
              if (from == id.toUpperCase()) continue;
              final title = data['title']?.toString().trim() ?? '';
              final body = data['body']?.toString().trim() ?? '';
              if (body.isEmpty) continue;
              // A running Windows or Mac app shows the alert itself. A phone
              // in the background already receives the push.
              final desktop =
                  defaultTargetPlatform == TargetPlatform.windows ||
                  defaultTargetPlatform == TargetPlatform.macOS;
              final state = WidgetsBinding.instance.lifecycleState;
              final inFront =
                  state == null ||
                  state == AppLifecycleState.resumed ||
                  state == AppLifecycleState.inactive;
              if (!desktop && !inFront) continue;
              await AgencyPush.showText(
                title: title.isEmpty ? 'The Alpha Agency' : title,
                body: body,
                kind: title.toLowerCase().contains('punch')
                    ? 'punch'
                    : 'admin_alert',
              );
            }
          },
          onError: (Object error, StackTrace stack) {
            debugPrint('Admin alerts were not read: $error\n$stack');
          },
        );
  }

  static Future<void> stop() async {
    await _watch?.cancel();
    _watch = null;
    _employee = '';
    _primed = false;
    StudioAlerts.adminWatching = false;
  }

  static Future<void> _publish({
    required String title,
    required String body,
    required String employeeId,
  }) {
    return _alerts.add({
      'title': title,
      'body': body,
      'from_employee_id': employeeId,
      'sent_at': DateTime.now().toIso8601String(),
    });
  }
}
