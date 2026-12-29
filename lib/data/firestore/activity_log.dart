import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../app_const.dart';
import '../notifications/notification_sender.dart';
import '../notifications/task_chat_link.dart';
import 'app_const_directory.dart';
import 'office_directory.dart';

/// Prefix of [Activity.ref] when it points at a chat room instead of a task.
const chatRef = 'chat:';

enum ActivityKind {
  punchIn,
  punchOut,
  taskAdded,
  taskAssigned,
  taskClosed,
  taskReopened,
  comment,
  mention,
  leave,
}

class Activity {
  const Activity({
    required this.id,
    required this.kind,
    required this.text,
    required this.actorId,
    required this.actorName,
    required this.targetId,
    required this.targetName,
    required this.at,
    this.ref = '',
    this.ownerId = '',
    this.ownerName = '',
  });

  final String id;
  final ActivityKind kind;
  final String text;
  final String actorId;
  final String actorName;
  final String targetId;
  final String targetName;
  final DateTime at;

  /// The task id this is about, when there is one.
  final String ref;

  /// Whose task [ref] is, when that is not [targetId], such as a team lead's copy.
  final String ownerId;
  final String ownerName;

  /// A copy sent to a team lead. The studio feed already has the original.
  bool get isLeadCopy => ownerId.isNotEmpty;

  /// True when someone else did this to [targetId].
  bool get byOther =>
      actorId.trim().toUpperCase() != targetId.trim().toUpperCase();
}

/// One record that is written for [Activity] in Firestore.
class ActivityEntry {
  const ActivityEntry({
    required this.kind,
    required this.text,
    required this.actorId,
    required this.actorName,
    required this.targetId,
    required this.targetName,
    this.ref = '',
    this.ownerId = '',
    this.ownerName = '',
  });

  final ActivityKind kind;
  final String text;
  final String actorId;
  final String actorName;
  final String targetId;
  final String targetName;
  final String ref;
  final String ownerId;
  final String ownerName;
}

class ActivityPage {
  const ActivityPage({
    required this.items,
    required this.hasMore,
    this.cursor,
    this.localItems,
    this.localOffset = 0,
  });

  final List<Activity> items;
  final bool hasMore;
  final DocumentSnapshot<Map<String, dynamic>>? cursor;

  /// Set when one person's activity had to be read without server ordering.
  final List<Activity>? localItems;
  final int localOffset;
}

class ActivityLog {
  static final _activity = FirebaseFirestore.instance.collection('activity');

  static Future<void> record({
    required ActivityKind kind,
    required String text,
    required String actorId,
    required String actorName,
    String? targetId,
    String? targetName,
    String ref = '',
  }) {
    return recordAll([
      ActivityEntry(
        kind: kind,
        text: text,
        actorId: actorId,
        actorName: actorName,
        targetId: targetId ?? actorId,
        targetName: targetName ?? actorName,
        ref: ref,
      ),
    ]);
  }

  static Future<void> recordAll(List<ActivityEntry> entries) async {
    final kept = [
      for (final entry in entries)
        if (entry.text.trim().isNotEmpty && entry.targetId.trim().isNotEmpty)
          entry,
    ];
    if (kept.isEmpty) return;
    try {
      final batch = FirebaseFirestore.instance.batch();
      final at = DateTime.now().toIso8601String();
      for (final entry in kept) {
        batch.set(_activity.doc(), {
          'kind': entry.kind.name,
          'text': entry.text.trim(),
          'actor_id': entry.actorId.trim().toUpperCase(),
          'actor_name': entry.actorName.trim(),
          'target_id': entry.targetId.trim().toUpperCase(),
          'target_name': entry.targetName.trim(),
          if (entry.ref.trim().isNotEmpty) 'ref': entry.ref.trim(),
          if (entry.ownerId.trim().isNotEmpty)
            'owner_id': entry.ownerId.trim().toUpperCase(),
          if (entry.ownerName.trim().isNotEmpty)
            'owner_name': entry.ownerName.trim(),
          'at': at,
          'created_at': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      unawaited(_notify(kept));
    } on Object catch (error, stack) {
      debugPrint('Activity was not saved: $error\n$stack');
    }
  }

  /// Sends each new activity to the people it concerns.
  /// Punch in is already sent to admins by the punch alert.
  static Future<void> _notify(List<ActivityEntry> entries) async {
    for (final entry in entries) {
      // The task chat notifies the mentioned person itself.
      if (entry.ref.startsWith(taskChatRef)) continue;
      if (entry.kind == ActivityKind.punchIn) {
        // The person's own punch in is sent to admins by the punch alert.
        // A punch recorded by an admin for someone else goes to that person.
        final actor = entry.actorId.trim().toUpperCase();
        final target = entry.targetId.trim().toUpperCase();
        if (target.isNotEmpty && target != actor) {
          await NotificationSender.toPeople(
            employeeIds: [target],
            title: 'Punch in',
            message: entry.text,
            type: 'punch',
          );
          if (AppConst.adminIds.isEmpty) {
            await AppConstDirectory.ensure();
          }
          final admins = AppConst.adminIds.where((id) {
            final admin = id.trim().toUpperCase();
            return admin != actor && admin != target;
          }).toList();
          if (admins.isNotEmpty) {
            await NotificationSender.toPeople(
              employeeIds: admins,
              title: 'Punch in',
              message: entry.text,
              type: 'activity',
            );
          }
        }
        continue;
      }
      // A chat message already notifies everyone in that conversation.
      // Admins still see the mention in Activity, so they are notified below.
      final chatMention =
          entry.kind == ActivityKind.mention &&
          entry.ref.trim().startsWith(chatRef);
      final actor = entry.actorId.trim().toUpperCase();
      final target = entry.targetId.trim().toUpperCase();
      final title = switch (entry.kind) {
        ActivityKind.punchIn => 'Punch in',
        ActivityKind.punchOut => 'Punch out',
        ActivityKind.taskAdded ||
        ActivityKind.taskAssigned ||
        ActivityKind.taskClosed ||
        ActivityKind.taskReopened => 'Tasks',
        ActivityKind.comment => 'Comment',
        ActivityKind.mention => 'Mention',
        ActivityKind.leave => 'Leave',
      };
      final type = switch (entry.kind) {
        ActivityKind.punchIn || ActivityKind.punchOut => 'punch',
        ActivityKind.leave => 'leave',
        ActivityKind.mention => 'mention',
        ActivityKind.comment => 'comment',
        _ => 'task',
      };
      final targetNotified =
          !chatMention && target.isNotEmpty && target != actor;
      if (targetNotified) {
        await NotificationSender.toPeople(
          employeeIds: [target],
          title: title,
          message: entry.text,
          type: type,
        );
      }
      // Team-lead copies are hidden from the admin Activity feed, and the
      // original entry already notifies admins.
      if (entry.ownerId.trim().isNotEmpty) continue;
      if (AppConst.adminIds.isEmpty) {
        await AppConstDirectory.ensure();
      }
      // Admins see every activity in the studio feed, so each one notifies them.
      final admins = AppConst.adminIds.where((id) {
        final admin = id.trim().toUpperCase();
        if (admin == actor) return false;
        if (targetNotified && admin == target) return false;
        return true;
      }).toList();
      if (admins.isEmpty) continue;
      await NotificationSender.toPeople(
        employeeIds: admins,
        title: title,
        message: entry.text,
        type: 'activity',
      );
    }
  }

  /// Everything in the studio, newest first.
  static Future<List<Activity>?> everyone({int limit = 300}) async {
    final page = await pageFor(admin: true, employeeId: '', limit: limit);
    return page?.items;
  }

  /// What other people did for [employeeId], newest first.
  static Future<List<Activity>?> forPerson(
    String employeeId, {
    int limit = 200,
  }) async {
    final page = await pageFor(
      admin: false,
      employeeId: employeeId,
      limit: limit,
    );
    return page?.items;
  }

  /// One page of activity from Firestore, newest first.
  ///
  /// Pass [after] from the previous page to read the next page.
  /// When the ordered query for one person needs an index that is not
  /// available, that person's records are read once and paged locally.
  static Future<ActivityPage?> pageFor({
    required bool admin,
    required String employeeId,
    int limit = 20,
    DocumentSnapshot<Map<String, dynamic>>? after,
    int localOffset = 0,
    List<Activity>? localItems,
  }) async {
    final id = employeeId.trim().toUpperCase();
    if (!admin && id.isEmpty) {
      return const ActivityPage(items: [], hasMore: false);
    }
    if (localItems != null) {
      return _localPage(localItems, localOffset, limit);
    }
    try {
      Query<Map<String, dynamic>> query = admin
          ? _activity.orderBy('at', descending: true)
          : _activity
                .where('target_id', isEqualTo: id)
                .orderBy('at', descending: true);
      if (after != null) query = query.startAfterDocument(after);
      final snap = await query.limit(limit).get();
      final items = [
        for (final doc in snap.docs) ?_activityOf(doc.id, doc.data()),
      ].where((item) => admin ? !item.isLeadCopy : item.byOther).toList();
      return ActivityPage(
        items: items,
        hasMore: snap.docs.length >= limit,
        cursor: snap.docs.isEmpty ? after : snap.docs.last,
      );
    } on FirebaseException catch (error, stack) {
      if (!admin && error.code == 'failed-precondition') {
        final all = await _personItems(id);
        if (all == null) return null;
        return _localPage(all, 0, limit);
      }
      debugPrint('Activity was not read: $error\n$stack');
      return null;
    } on Object catch (error, stack) {
      debugPrint('Activity was not read: $error\n$stack');
      return null;
    }
  }

  static ActivityPage _localPage(List<Activity> all, int offset, int limit) {
    final start = offset.clamp(0, all.length);
    final end = (start + limit).clamp(0, all.length);
    return ActivityPage(
      items: all.sublist(start, end),
      hasMore: end < all.length,
      localItems: all,
      localOffset: end,
    );
  }

  static Future<List<Activity>?> _personItems(String id) async {
    try {
      final snap = await _activity.where('target_id', isEqualTo: id).get();
      return [for (final doc in snap.docs) ?_activityOf(doc.id, doc.data())]
          .where((item) => item.byOther)
          .toList()
        ..sort((a, b) => b.at.compareTo(a.at));
    } on Object catch (error, stack) {
      debugPrint('Activity was not read: $error\n$stack');
      return null;
    }
  }

  /// How many feed items are newer than [since] for this person.
  static Future<int> unreadCount({
    required String employeeId,
    required bool admin,
    DateTime? since,
  }) async {
    final items = admin
        ? await everyone(limit: 80)
        : await forPerson(employeeId, limit: 80);
    if (items == null) return 0;
    final me = employeeId.trim().toUpperCase();
    var count = 0;
    for (final item in items) {
      if (since != null && !item.at.isAfter(since)) break;
      // Your own actions do not bump the badge.
      if (item.actorId.trim().toUpperCase() == me) continue;
      count += 1;
    }
    return count;
  }

  /// Employee id of the lead of [department], or empty when it has none.
  static String leadOf(String department) {
    final key = department.trim().toLowerCase();
    if (key.isEmpty) return '';
    for (final item in AppConst.departments) {
      if (item.name.trim().toLowerCase() == key) {
        return item.leadId.trim().toUpperCase();
      }
    }
    return '';
  }

  /// People named with `@` in [body]. A name matches by first name or full name.
  static List<OfficePerson> mentioned(String body, List<OfficePerson> people) {
    final tags = RegExp(r'@([A-Za-z][\w.]*)')
        .allMatches(body)
        .map((match) => match.group(1)!.toLowerCase())
        .toSet();
    if (tags.isEmpty) return const [];
    final found = <String, OfficePerson>{};
    for (final person in people) {
      final name = person.name.trim().toLowerCase();
      if (name.isEmpty) continue;
      final first = name.split(RegExp(r'\s+')).first;
      final joined = name.replaceAll(RegExp(r'\s+'), '');
      if (tags.contains(first) || tags.contains(joined)) {
        found[person.employeeId.trim().toUpperCase()] = person;
      }
    }
    return found.values.toList();
  }

  static Activity? _activityOf(String id, Map<String, dynamic> data) {
    final text = data['text']?.toString().trim() ?? '';
    final at = DateTime.tryParse('${data['at']}');
    if (text.isEmpty || at == null) return null;
    final kind = ActivityKind.values.firstWhere(
      (item) => item.name == data['kind'],
      orElse: () => ActivityKind.comment,
    );
    return Activity(
      id: id,
      kind: kind,
      text: text,
      actorId: data['actor_id']?.toString() ?? '',
      actorName: data['actor_name']?.toString() ?? '',
      targetId: data['target_id']?.toString() ?? '',
      targetName: data['target_name']?.toString() ?? '',
      at: at,
      ref: data['ref']?.toString() ?? '',
      ownerId: data['owner_id']?.toString() ?? '',
      ownerName: data['owner_name']?.toString() ?? '',
    );
  }
}
