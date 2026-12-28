import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

import '../../app_const.dart';
import '../../domain/models/chat.dart';
import '../api/studio_api.dart';
import '../chat/chat_directory.dart';
import '../firestore/app_const_directory.dart';
import 'chat_notice.dart';

/// Sends push notifications through the `push_outbox` Cloud Function, so a
/// killed phone or Mac still receives the alert. The studio API is the fallback.
///
/// Each person can have a phone token in `fcm_token` and a Windows or macOS
/// token in `fcm_token_software`.
///
/// If the phone app is open and the Mac or Windows app is not, only the phone
/// is notified. If the Mac or Windows app is open and the phone app is not,
/// only that software token is notified. If both are open, or neither is open,
/// both tokens are notified.
///
/// A chat message is sent to the phone when Message is on, unless that same
/// conversation is open in the Windows or macOS app. Software still receives
/// chat unless that conversation is open. Phones do not offer chat.
/// `notify_messages` turns chat pushes off on the phone only.
/// Admin recipients ignore the phone notification toggles.
class NotificationSender {
  static final StudioApi _api = StudioApi();
  static final _users = FirebaseFirestore.instance.collection('user');
  static const _freshFor = Duration(seconds: 90);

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
      if (AppConst.adminIds.isEmpty) {
        await AppConstDirectory.ensure();
      }
      final users = await _users.get();
      for (final doc in users.docs) {
        final data = doc.data();
        final id = _key(data['employee_id']?.toString() ?? doc.id);
        final docId = _key(doc.id);
        if (wanted != null && !wanted.contains(id) && !wanted.contains(docId)) {
          continue;
        }
        if (skip.isNotEmpty && (id == skip || docId == skip)) continue;
        final admin = AppConst.isAdmin(id) || AppConst.isAdmin(docId);
        if (!admin && !_flagOn(data['notify_enabled'])) continue;

        final sessions = <Map<dynamic, dynamic>>[
          ...?activity[id],
          if (docId != id) ...?activity[docId],
        ].where((session) => _fresh(session, now)).toList();

        final phoneOpen = sessions.any(
          (session) =>
              session['open'] == true && session['platform'] == 'phone',
        );
        final softwareOpen = sessions.any(
          (session) =>
              session['open'] == true && session['platform'] == 'software',
        );
        final send = ChatNotice.targets(
          chat: type.trim().toLowerCase() == 'chat',
          notifyEnabled: true,
          notifyMessages: admin || _flagOn(data['notify_messages']),
          roomOpen: ChatNotice.roomOpen(sessions: sessions, roomId: roomId),
          phoneOpen: phoneOpen,
          softwareOpen: softwareOpen,
        );

        if (send.phone) {
          final token = data['fcm_token']?.toString().trim() ?? '';
          if (token.isNotEmpty) tokens.add(token);
        }
        if (send.software) {
          final token = data['fcm_token_software']?.toString().trim() ?? '';
          if (token.isNotEmpty) tokens.add(token);
        }
      }
      if (tokens.isEmpty) return 0;
      final heading = title.trim().isEmpty ? 'The Alpha Agency' : title.trim();
      try {
        await FirebaseFirestore.instance.collection('push_outbox').add({
          'employee_ids': wanted?.toList(),
          'except': skip,
          'title': heading,
          'body': message.trim(),
          'kind': type,
          'type': type,
          'image': image,
          if (roomId.isNotEmpty) 'room_id': roomId,
          'created_at': FieldValue.serverTimestamp(),
        });
        return tokens.length;
      } on Object catch (error, stack) {
        debugPrint('Push outbox was not written: $error\n$stack');
      }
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

  static bool _flagOn(Object? value) {
    if (value == null) return true;
    if (value is bool) return value;
    return '$value'.toLowerCase() != 'false';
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
