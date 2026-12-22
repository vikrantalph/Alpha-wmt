import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

import '../../app_const.dart';
import '../../domain/models/chat.dart';
import '../api/studio_api.dart';
import '../chat/chat_directory.dart';

/// Sends push notifications through
/// `https://projects.thealphagency.com/apis/v1/send_notification`.
///
/// Each person can have a phone token in `fcm_token` and a Windows or macOS
/// token in `fcm_token_software`.
///
/// If the phone app is open and the Mac or Windows app is not, only the phone
/// is notified. If the Mac or Windows app is open and the phone app is not,
/// only that software token is notified. If both are open, or neither is open,
/// both tokens are notified.
///
/// A chat message is not sent to someone who has that conversation open.
class NotificationSender {
  static final StudioApi _api = StudioApi();
  static final _users = FirebaseFirestore.instance.collection('user');
  static const _freshFor = Duration(minutes: 3);

  static String _key(String id) => chatKey(id);

  /// Sends to the open devices of [employeeIds].
  /// When [employeeIds] is null, every user receives it.
  /// [except] is left out, which is normally the person who caused it.
  static Future<int> toPeople({
    required Iterable<String>? employeeIds,
    required String title,
    required String message,
    required String type,
    String image = '',
    String except = '',
    String roomId = '',
  }) async {
    if (message.trim().isEmpty && title.trim().isEmpty) return 0;
    try {
      final wanted = employeeIds
          ?.map(_key)
          .where((id) => id.isNotEmpty)
          .toSet();
      final skip = _key(except);
      final activity = await _activity();
      final now = DateTime.now().millisecondsSinceEpoch;
      final tokens = <String>{};
      final users = await _users.get();
      for (final doc in users.docs) {
        final data = doc.data();
        final id = _key(data['employee_id']?.toString() ?? doc.id);
        final docId = _key(doc.id);
        if (wanted != null && !wanted.contains(id) && !wanted.contains(docId)) {
          continue;
        }
        if (skip.isNotEmpty && (id == skip || docId == skip)) continue;

        final sessions = <Map<dynamic, dynamic>>[
          ...?activity[id],
          if (docId != id) ...?activity[docId],
        ].where((session) => _fresh(session, now)).toList();

        // While this person has Chat open on any device, a chat message
        // is not sent to their phone or to their Mac.
        if (type == 'chat' &&
            sessions.any(
              (session) =>
                  session['open'] == true &&
                  (session['chat_visible'] == true ||
                      (roomId.isNotEmpty &&
                          session['open_room']?.toString() == roomId)),
            )) {
          continue;
        }

        final phoneOpen = sessions.any(
          (session) =>
              session['open'] == true && session['platform'] == 'phone',
        );
        final softwareOpen = sessions.any(
          (session) =>
              session['open'] == true && session['platform'] == 'software',
        );
        final sendPhone = !softwareOpen || phoneOpen;
        final sendSoftware = !phoneOpen || softwareOpen;

        if (sendPhone) {
          final token = data['fcm_token']?.toString().trim() ?? '';
          if (token.isNotEmpty) tokens.add(token);
        }
        if (sendSoftware) {
          final token = data['fcm_token_software']?.toString().trim() ?? '';
          if (token.isNotEmpty) tokens.add(token);
        }
      }
      if (tokens.isEmpty) return 0;
      final heading = title.trim().isEmpty ? 'The Alpha Agency' : title.trim();
      final results = await Future.wait([
        for (final token in tokens)
          _api.sendNotification(
            deviceToken: token,
            title: heading,
            message: message.trim(),
            image: image,
            payloadData: {
              'type': type,
              'kind': type,
              'title': heading,
              'body': message.trim(),
              if (roomId.isNotEmpty) 'room_id': roomId,
            },
          ),
      ]);
      return results.where((sent) => sent).length;
    } on Object catch (error, stack) {
      debugPrint('Notification was not sent: $error\n$stack');
      return 0;
    }
  }

  static bool _fresh(Map<dynamic, dynamic> session, int now) {
    final at = session['at'];
    if (at is! num) return false;
    return now - at.toInt() <= _freshFor.inMilliseconds;
  }

  static Future<Map<String, List<Map<dynamic, dynamic>>>> _activity() async {
    final result = <String, List<Map<dynamic, dynamic>>>{};
    try {
      final snap = await FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: chatDatabaseUrl,
      ).ref('chat/active_devices').get();
      final value = snap.value;
      if (value is! Map) return result;
      for (final person in value.entries) {
        final sessions = person.value;
        if (sessions is! Map) continue;
        result[_key(person.key.toString())] = [
          for (final session in sessions.values)
            if (session is Map) session,
        ];
      }
    } on Object catch (error) {
      debugPrint('Open devices were not read: $error');
    }
    return result;
  }

  static Future<int> toAdmins({
    required String title,
    required String message,
    required String type,
    String except = '',
  }) {
    return toPeople(
      employeeIds: AppConst.adminIds,
      title: title,
      message: message,
      type: type,
      except: except,
    );
  }
}
