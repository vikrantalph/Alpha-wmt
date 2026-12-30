import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../firestore/project_task_directory.dart';
import 'agency_push.dart';
import 'notification_sender.dart';
import 'studio_alerts.dart';
import 'task_chat_link.dart';

/// Push notifications for project tasks, sent to the people tagged on them.
abstract final class TaskNotifications {
  static final _events = FirebaseFirestore.instance
      .collection('appconst')
      .doc('task_notifications');

  static void send({
    required Iterable<ProjectTeamMember> people,
    required String title,
    required String message,
    String actorId = '',
    String link = '',
  }) {
    final ids = <String>{
      for (final person in people)
        if (person.id.trim().isNotEmpty) person.id.trim(),
    };
    if (ids.isEmpty) return;
    unawaited(
      NotificationSender.toPeople(
        employeeIds: ids,
        title: title,
        message: message,
        type: 'task',
        except: actorId,
        roomId: link,
      ).catchError((Object error, StackTrace stack) {
        debugPrint('Task notification was not sent: $error\n$stack');
        return 0;
      }),
    );
    unawaited(
      _storeForWindows(
        ids: ids,
        title: title,
        message: message,
        actorId: actorId,
        link: link,
      ),
    );
  }

  /// Windows cannot receive push messages, so each task notification is also
  /// saved here and shown by the running Windows app.
  static Future<void> _storeForWindows({
    required Set<String> ids,
    required String title,
    required String message,
    required String actorId,
    required String link,
  }) async {
    final event = <String, Object?>{
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'recipients': [for (final id in ids) id.trim().toUpperCase()],
      'actor_id': actorId.trim().toUpperCase(),
      'title': title.trim(),
      'body': message.trim(),
      if (link.isNotEmpty) 'link': link,
      'at': DateTime.now().toUtc().toIso8601String(),
    };
    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final snapshot = await transaction.get(_events);
        final raw = snapshot.data()?['events'];
        final events = <Map<String, Object?>>[
          if (raw is List)
            for (final item in raw)
              if (item is Map) Map<String, Object?>.from(item),
        ];
        events.add(event);
        final kept = events.length > 100
            ? events.sublist(events.length - 100)
            : events;
        transaction.set(_events, {'events': kept}, SetOptions(merge: true));
      });
    } on Object catch (error, stack) {
      debugPrint('Windows task notification was not saved: $error\n$stack');
    }
  }

  /// Finds the chat behind a push whose text is [body], for pushes that
  /// arrive without their link.
  static Future<String?> linkFor(String employeeId, String body) async {
    final id = employeeId.trim().toUpperCase();
    String plain(String value) => value.replaceAll(RegExp(r'\s+'), ' ').trim();
    try {
      final raw = (await _events.get()).data()?['events'];
      if (raw is! List) return null;
      for (final event in raw.reversed) {
        if (event is! Map) continue;
        final link = event['link']?.toString();
        final recipients = event['recipients'];
        if (!TaskChatLink.matches(link) || recipients is! List) continue;
        if (!recipients.any((value) => '$value'.trim().toUpperCase() == id)) {
          continue;
        }
        if (plain('${event['body'] ?? ''}') == plain(body)) return link;
      }
    } on Object catch (error) {
      debugPrint('Task chat link was not found: $error');
    }
    return null;
  }
}

/// Shows project task notifications on Windows while the app is running.
class WindowsTaskAlerts {
  static StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _watch;
  static String _employee = '';
  static final Set<String> _seen = {};
  static bool _ready = false;

  static DocumentReference<Map<String, dynamic>> get _events =>
      FirebaseFirestore.instance
          .collection('appconst')
          .doc('task_notifications');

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
    StudioAlerts.taskWatching = true;
    _watch = _events.snapshots().listen(
      (snapshot) {
        final raw = snapshot.data()?['events'];
        final events = [
          if (raw is List)
            for (final item in raw)
              if (item is Map) item,
        ];
        if (!_ready) {
          for (final event in events) {
            _seen.add(event['id']?.toString() ?? '');
          }
          _ready = true;
          return;
        }
        for (final event in events) {
          final eventId = event['id']?.toString() ?? '';
          if (eventId.isEmpty || !_seen.add(eventId)) continue;
          final actor =
              event['actor_id']?.toString().trim().toUpperCase() ?? '';
          if (actor == id) continue;
          final recipients = event['recipients'];
          if (recipients is! List) continue;
          final addressed = recipients.any(
            (recipient) => recipient.toString().trim().toUpperCase() == id,
          );
          if (!addressed) continue;
          final title = event['title']?.toString().trim() ?? '';
          final body = event['body']?.toString().trim() ?? '';
          if (body.isEmpty && title.isEmpty) continue;
          unawaited(
            AgencyPush.showText(
              title: title.isEmpty ? 'The Alpha Agency' : title,
              body: body.isEmpty ? title : body,
              kind: 'task',
              link: event['link']?.toString() ?? '',
            ),
          );
        }
      },
      onError: (Object error, StackTrace stack) {
        debugPrint('Windows task notifications were not read: $error\n$stack');
      },
    );
  }

  static Future<void> stop() async {
    await _watch?.cancel();
    _watch = null;
    _employee = '';
    _seen.clear();
    _ready = false;
    StudioAlerts.taskWatching = false;
  }
}
