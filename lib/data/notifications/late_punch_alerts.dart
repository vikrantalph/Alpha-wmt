import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app_const.dart';
import '../../ui/core/format.dart';
import '../firestore/app_const_directory.dart';
import '../firestore/user_directory.dart';
import 'agency_push.dart';
import 'local_alert.dart';
import 'studio_alerts.dart';

/// Asks the team lead and admins to punch someone in after punch in closes.
class LatePunchAlerts {
  static const _seenKey = 'late_punch_seen';
  static final _requests = FirebaseFirestore.instance.collection('late_punch');
  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _watch;
  static String _employee = '';
  static var _primed = false;

  /// Records one late punch-in attempt per person per day.
  static Future<void> request({
    required String employeeId,
    required String name,
    required DateTime at,
  }) async {
    final id = employeeId.trim().toUpperCase();
    if (id.isEmpty) return;
    if (AppConst.departments.every((item) => item.leadId.trim().isEmpty) ||
        AppConst.adminIds.isEmpty) {
      await AppConstDirectory.ensure();
    }
    final department = await UserDirectory.departmentOf(id) ?? '';
    final leadId = _leadId(department);
    final day =
        '${at.year.toString().padLeft(4, '0')}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
    final person = name.trim().isEmpty ? id : name.trim();
    try {
      final ref = _requests.doc('${id}_$day');
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final existing = await transaction.get(ref);
        if (existing.exists) return;
        transaction.set(ref, {
          'employee_id': id,
          'name': person,
          'department': department,
          'lead_id': leadId,
          'day': day,
          'attempted_at': at.toIso8601String(),
          'title': 'Late punch in',
          'body':
              '$person tried to punch in at ${formatHm(at)}. Punch in is closed.',
          'sent_at': DateTime.now().toIso8601String(),
        });
      });
    } on Object catch (error, stack) {
      debugPrint('Late punch request was not saved: $error\n$stack');
    }
  }

  /// Shows a late punch request to admins and that person's team lead.
  static Future<void> watch(String employeeId) async {
    final id = employeeId.trim().toUpperCase();
    if (_watch != null && _employee == id) return;
    await stop();
    if (id.isEmpty) return;
    _employee = id;
    if (AppConst.adminIds.isEmpty ||
        AppConst.departments.every((item) => item.leadId.trim().isEmpty)) {
      await AppConstDirectory.ensure();
    }
    final prefs = await SharedPreferences.getInstance();
    var seen = prefs.getString(_seenKey) ?? '';
    if (seen.isEmpty) {
      seen = DateTime.now()
          .subtract(const Duration(minutes: 1))
          .toIso8601String();
      await prefs.setString(_seenKey, seen);
    }
    _primed = false;
    _watch = _requests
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
              StudioAlerts.latePunchWatching = true;
              return;
            }
            for (final change in snap.docChanges) {
              if (change.type == DocumentChangeType.removed) continue;
              final data = change.doc.data();
              if (data == null) continue;
              final sentAt = data['sent_at']?.toString() ?? '';
              if (sentAt.isEmpty || sentAt.compareTo(seen) <= 0) continue;
              seen = sentAt;
              await prefs.setString(_seenKey, seen);
              final from =
                  data['employee_id']?.toString().trim().toUpperCase() ?? '';
              if (from == id) continue;
              if (!_receives(id, data)) continue;
              final title = data['title']?.toString().trim() ?? '';
              final body = data['body']?.toString().trim() ?? '';
              if (body.isEmpty) continue;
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
                title: title.isEmpty ? 'Late punch in' : title,
                body: body,
                kind: 'late_punch',
              );
            }
          },
          onError: (Object error, StackTrace stack) {
            debugPrint('Late punch alerts were not read: $error\n$stack');
          },
        );
  }

  static Future<void> stop() async {
    await _watch?.cancel();
    _watch = null;
    _employee = '';
    _primed = false;
    StudioAlerts.latePunchWatching = false;
  }

  static bool _receives(String me, Map<String, dynamic> data) {
    if (AppConst.isAdmin(me)) return true;
    final lead = data['lead_id']?.toString().trim().toUpperCase() ?? '';
    if (lead.isNotEmpty && lead == me) return true;
    final department = data['department']?.toString() ?? '';
    return _leadId(department) == me;
  }

  static String _leadId(String department) {
    final name = department.trim().toLowerCase();
    if (name.isEmpty) return '';
    for (final item in AppConst.departments) {
      if (item.name.trim().toLowerCase() == name) {
        return item.leadId.trim().toUpperCase();
      }
    }
    return '';
  }
}
