import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../app_const.dart';
import '../firestore/activity_log.dart';
import '../firestore/app_const_directory.dart';
import 'agency_push.dart';
import 'studio_alerts.dart';
import 'task_chat_link.dart';

/// While the Windows or Mac app is running, new activity is shown as a local
/// notification. Windows has no push. A running Mac can miss the system banner
/// even when the phone receives the same push. Admins see punch in, punch out,
/// task updates, and the other activity in the studio feed.
class WindowsActivityAlerts {
  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _watch;
  static String _employee = '';
  static final Set<String> _seen = {};
  static bool _ready = false;

  static Future<void> watch(String employeeId) async {
    if (defaultTargetPlatform != TargetPlatform.windows &&
        defaultTargetPlatform != TargetPlatform.macOS) {
      return;
    }
    final id = employeeId.trim().toUpperCase();
    if (id.isEmpty) {
      await stop();
      return;
    }
    if (_watch != null && _employee == id) return;
    await stop();
    _employee = id;
    StudioAlerts.activityWatching = true;
    if (AppConst.adminIds.isEmpty) {
      await AppConstDirectory.ensure();
    }
    _watch = FirebaseFirestore.instance
        .collection('activity')
        .orderBy('at', descending: true)
        .limit(30)
        .snapshots()
        .listen(
          (snap) {
            if (!_ready) {
              for (final doc in snap.docs) {
                _seen.add(doc.id);
              }
              _ready = true;
              return;
            }
            for (final change in snap.docChanges) {
              if (change.type != DocumentChangeType.added) continue;
              if (!_seen.add(change.doc.id)) continue;
              final data = change.doc.data();
              if (data == null) continue;
              unawaited(_show(id, data));
            }
          },
          onError: (Object error, StackTrace stack) {
            debugPrint('Windows activity alerts were not read: $error\n$stack');
          },
        );
  }

  static Future<void> stop() async {
    await _watch?.cancel();
    _watch = null;
    _employee = '';
    _seen.clear();
    _ready = false;
    StudioAlerts.activityWatching = false;
  }

  static Future<void> _show(String me, Map<String, dynamic> data) async {
    final text = data['text']?.toString().trim() ?? '';
    if (text.isEmpty) return;
    final actor = data['actor_id']?.toString().trim().toUpperCase() ?? '';
    final target = data['target_id']?.toString().trim().toUpperCase() ?? '';
    final kind = data['kind']?.toString() ?? '';
    final owner = data['owner_id']?.toString().trim() ?? '';
    final ref = data['ref']?.toString().trim() ?? '';
    if (actor == me) return;

    // Task chat mentions already show their own notification.
    if (ref.startsWith(taskChatRef)) return;

    // A chat message already shows its own notification.
    if (kind == ActivityKind.mention.name && ref.startsWith(chatRef)) return;

    // The person's own punch in is shown by the admin alert listener.
    if (kind == ActivityKind.punchIn.name && actor == target) return;

    final admin = AppConst.isAdmin(me);
    if (admin) {
      if (owner.isNotEmpty) return;
    } else if (target != me) {
      return;
    }

    final title = switch (kind) {
      'punchIn' => 'Punch in',
      'punchOut' => 'Punch out',
      'taskAdded' ||
      'taskAssigned' ||
      'taskClosed' ||
      'taskReopened' => 'Tasks',
      'comment' => 'Comment',
      'mention' => 'Mention',
      'leave' => 'Leave',
      _ => 'The Alpha Agency',
    };
    await AgencyPush.showText(
      title: title,
      body: text,
      kind: switch (kind) {
        'punchIn' || 'punchOut' => 'punch',
        'leave' => 'leave',
        'taskAdded' ||
        'taskAssigned' ||
        'taskClosed' ||
        'taskReopened' =>
          'task',
        _ => 'activity',
      },
      link: ref,
    );
  }
}
