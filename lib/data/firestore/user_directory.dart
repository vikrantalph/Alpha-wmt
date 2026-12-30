import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../api/studio_api.dart';

class UserDirectory {
  static final _users = FirebaseFirestore.instance.collection('user');

  /// True when this employee already signed in on a device.
  static Future<bool> hasDeviceLogin(String employeeId) async {
    final id = employeeId.trim();
    if (id.isEmpty) return false;
    try {
      final existing = await _users.doc(id).get();
      if (!existing.exists) return false;
      final value = existing.data()?['last_login_device_time'];
      if (value == null) return false;
      if (value is String && value.trim().isEmpty) return false;
      return true;
    } on Object catch (error, stack) {
      debugPrint('Device login was not read: $error\n$stack');
      return false;
    }
  }

  static Future<String?> departmentOf(String employeeId) async {
    final id = employeeId.trim();
    if (id.isEmpty) return null;
    try {
      final existing = await _users.doc(id).get();
      final value = existing.data()?['department']?.toString().trim() ?? '';
      if (value.isEmpty) return null;
      return value;
    } on Object catch (error, stack) {
      debugPrint('Department was not read: $error\n$stack');
      return null;
    }
  }

  static Future<bool> saveDepartment({
    required String employeeId,
    required String department,
  }) async {
    final id = employeeId.trim();
    final name = department.trim();
    if (id.isEmpty || name.isEmpty) return false;
    try {
      await _users.doc(id).set({'department': name}, SetOptions(merge: true));
      return true;
    } on Object catch (error, stack) {
      debugPrint('Department was not saved: $error\n$stack');
      return false;
    }
  }

  static const mockLock = Duration(days: 10);

  /// True while `mock_location` is set and the 10-day lock has not ended.
  /// A saved flag with no end date stays locked until an admin clears it.
  static bool mockLocked(Map<String, dynamic>? data) {
    if (data == null) return false;
    final flag = data['mock_location'];
    final on = flag == true || '$flag'.toLowerCase() == 'true';
    if (!on) return false;
    final until = DateTime.tryParse('${data['mock_location_until']}');
    if (until == null) return true;
    return DateTime.now().isBefore(until);
  }

  static Future<bool> isMockLocation(String employeeId) async {
    final status = await readMockLocation(employeeId);
    return status?.locked ?? false;
  }

  /// Null when the user record could not be read.
  static Future<({bool locked, DateTime? until})?> readMockLocation(
    String employeeId,
  ) async {
    final id = employeeId.trim();
    if (id.isEmpty) return (locked: false, until: null);
    final keys = {id, id.toUpperCase(), id.toLowerCase()}.toList();
    try {
      for (final key in keys) {
        final existing = await _users.doc(key).get();
        if (!existing.exists) continue;
        final found = _mockOf(existing.data());
        if (found.locked) return found;
      }
      final snapshot = await _users.where('employee_id', whereIn: keys).get();
      for (final doc in snapshot.docs) {
        final found = _mockOf(doc.data());
        if (found.locked) return found;
      }
      return (locked: false, until: null);
    } on Object catch (error, stack) {
      debugPrint('Mock location was not read: $error\n$stack');
      return null;
    }
  }

  static ({bool locked, DateTime? until}) _mockOf(Map<String, dynamic>? data) {
    final until = DateTime.tryParse('${data?['mock_location_until']}');
    return (locked: mockLocked(data), until: until);
  }

  static Future<bool> setMockLocation(
    String employeeId, {
    required bool mocked,
  }) async {
    final id = employeeId.trim();
    if (id.isEmpty) return false;
    try {
      if (!mocked) {
        await _users.doc(id).set({
          'mock_location': false,
          'mock_location_until': FieldValue.delete(),
        }, SetOptions(merge: true));
        return true;
      }
      final until = DateTime.now().add(mockLock);
      await _users.doc(id).set({
        'employee_id': id,
        'mock_location': true,
        'mock_location_until': until.toIso8601String(),
      }, SetOptions(merge: true));
      return true;
    } on Object catch (error, stack) {
      debugPrint('Mock location was not saved: $error\n$stack');
      return false;
    }
  }

  static Future<bool> isBlocked(String employeeId) async {
    final id = employeeId.trim();
    if (id.isEmpty) return false;
    try {
      final existing = await _users.doc(id).get();
      return existing.data()?['blocked'] == true;
    } on Object catch (error, stack) {
      debugPrint('Block status was not read: $error\n$stack');
      return false;
    }
  }

  static Future<bool> setBlocked(
    String employeeId, {
    required bool blocked,
  }) async {
    final id = employeeId.trim();
    if (id.isEmpty) return false;
    try {
      await _users.doc(id).update({'blocked': blocked});
      return true;
    } on Object catch (error, stack) {
      debugPrint('Block status was not saved: $error\n$stack');
      return false;
    }
  }

  /// Clears the saved phone so the next sign-in is treated as the first device.
  static Future<bool> allowNewDevice(String employeeId) async {
    final id = employeeId.trim();
    if (id.isEmpty) return false;
    try {
      await _users.doc(id).update({
        'last_login_device_time': FieldValue.delete(),
      });
      return true;
    } on Object catch (error, stack) {
      debugPrint('New device was not allowed: $error\n$stack');
      return false;
    }
  }

  /// Creates the employee document when that id is not already in `user`.
  static Future<void> ensure(
    StaffAccount account, {
    String? fcmToken,
    bool recordDevice = true,
    bool software = false,
  }) async {
    if (account.employeeId.isEmpty) return;
    final token = fcmToken?.trim();
    final hasToken = token != null && token.isNotEmpty;
    final tokenField = software ? 'fcm_token_software' : 'fcm_token';
    try {
      final ref = _users.doc(account.employeeId);
      final existing = await ref.get();
      final profile = <String, Object?>{
        'employee_id': account.employeeId,
        'username': account.username,
        'first_name': account.firstName,
        'last_name': account.lastName,
        'email': account.email,
        'mobile': account.mobile,
        if (recordDevice)
          'last_login_device_time': DateTime.now().toIso8601String(),
        if (hasToken) tokenField: token,
      };
      if (existing.exists) {
        await ref.set({
          ...profile,
          'is_punch_in': FieldValue.delete(),
          'is_attendance_visible': FieldValue.delete(),
          'is_superuser': FieldValue.delete(),
          'area_coverage': FieldValue.delete(),
        }, SetOptions(merge: true));
      } else {
        await ref.set({...profile, 'created_at': FieldValue.serverTimestamp()});
      }
      if (hasToken) {
        await releaseFcmToken(employeeId: account.employeeId, token: token);
      }
    } on Object catch (error, stack) {
      debugPrint('User was not saved: $error\n$stack');
    }
  }

  /// Writes [token] onto `user/{employeeId}` when that document already exists.
  ///
  /// Windows and macOS tokens go to `fcm_token_software`, so the phone token
  /// in `fcm_token` stays as it is.
  static Future<void> saveFcmToken({
    required String employeeId,
    required String token,
    bool software = false,
  }) async {
    final id = employeeId.trim();
    final fcm = token.trim();
    if (id.isEmpty || fcm.isEmpty) return;
    try {
      await _users.doc(id).set({
        software ? 'fcm_token_software' : 'fcm_token': fcm,
      }, SetOptions(merge: true));
      await releaseFcmToken(employeeId: id, token: fcm);
    } on Object catch (error, stack) {
      debugPrint('FCM token was not saved: $error\n$stack');
    }
  }

  /// Removes [token] from [employeeId] when that document still holds it.
  static Future<void> clearFcmToken({
    required String employeeId,
    required String token,
    bool software = false,
  }) async {
    final id = employeeId.trim();
    final fcm = token.trim();
    if (id.isEmpty || fcm.isEmpty) return;
    final field = software ? 'fcm_token_software' : 'fcm_token';
    try {
      final ref = _users.doc(id);
      final current = (await ref.get()).data()?[field]?.toString().trim() ?? '';
      if (current != fcm) return;
      await ref.set({field: FieldValue.delete()}, SetOptions(merge: true));
    } on Object catch (error, stack) {
      debugPrint('FCM token was not cleared: $error\n$stack');
    }
  }

  /// A device token belongs to one signed-in person. Older logins on the
  /// same Mac or phone must not keep receiving that person's alerts.
  static Future<void> releaseFcmToken({
    required String employeeId,
    required String token,
  }) async {
    final id = employeeId.trim().toUpperCase();
    final fcm = token.trim();
    if (id.isEmpty || fcm.isEmpty) return;
    try {
      final users = await _users.get();
      final batch = FirebaseFirestore.instance.batch();
      var writes = 0;
      for (final doc in users.docs) {
        final data = doc.data();
        final owner = (data['employee_id']?.toString() ?? doc.id)
            .trim()
            .toUpperCase();
        final docId = doc.id.trim().toUpperCase();
        if (owner == id || docId == id) continue;
        final updates = <String, Object?>{};
        if ((data['fcm_token']?.toString().trim() ?? '') == fcm) {
          updates['fcm_token'] = FieldValue.delete();
        }
        if ((data['fcm_token_software']?.toString().trim() ?? '') == fcm) {
          updates['fcm_token_software'] = FieldValue.delete();
        }
        if (updates.isEmpty) continue;
        batch.set(doc.reference, updates, SetOptions(merge: true));
        writes += 1;
      }
      if (writes > 0) await batch.commit();
    } on Object catch (error, stack) {
      debugPrint('Old FCM tokens were not released: $error\n$stack');
    }
  }

  /// Writes one punch. Returns false when Firebase did not save it.
  static Future<bool> recordPunch({
    required StaffAccount account,
    required String type,
    required double distance,
    required DateTime at,
    String? note,
  }) async {
    if (account.employeeId.isEmpty) return false;
    try {
      final trimmed = note?.trim();
      await FirebaseFirestore.instance.collection('punch').add({
        'employee_id': account.employeeId,
        'username': account.username,
        'first_name': account.firstName,
        'last_name': account.lastName,
        'email': account.email,
        'mobile': account.mobile,
        'type': type,
        'distance': distance.toStringAsFixed(1),
        'device_type': _deviceType,
        'punched_at': at.toIso8601String(),
        'created_at': FieldValue.serverTimestamp(),
        if (trimmed != null && trimmed.isNotEmpty) 'note': trimmed,
      });
      return true;
    } on Object catch (error, stack) {
      debugPrint('Punch was not saved: $error\n$stack');
      return false;
    }
  }

  /// Writes a punch an admin or team lead recorded for someone else.
  static Future<bool> recordNamedPunch({
    required String employeeId,
    required String name,
    required String type,
    required DateTime at,
    String note = 'Punched in by admin',
  }) async {
    final id = employeeId.trim();
    if (id.isEmpty) return false;
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    final first = parts.isEmpty || parts.first == id ? '' : parts.first;
    final last = parts.length > 1 ? parts.sublist(1).join(' ') : '';
    try {
      await FirebaseFirestore.instance.collection('punch').add({
        'employee_id': id,
        'first_name': first,
        'last_name': last,
        'type': type,
        'distance': '1.0',
        'device_type': _deviceType,
        'punched_at': at.toIso8601String(),
        'created_at': FieldValue.serverTimestamp(),
        'note': note.trim().isEmpty ? 'Punched in by admin' : note.trim(),
      });
      return true;
    } on Object catch (error, stack) {
      debugPrint('Punch was not saved: $error\n$stack');
      return false;
    }
  }

  /// Phone notification choices. Missing fields stay on.
  static Future<({bool notifications, bool messages})?> readNotifyPrefs(
    String employeeId,
  ) async {
    final id = employeeId.trim();
    if (id.isEmpty) return (notifications: true, messages: true);
    try {
      final existing = await _users.doc(id).get();
      final data = existing.data();
      return (
        notifications: _flagOn(data?['notify_enabled']),
        messages: _flagOn(data?['notify_messages']),
      );
    } on Object catch (error, stack) {
      debugPrint('Notification choices were not read: $error\n$stack');
      return null;
    }
  }

  static Future<bool> saveNotifyPrefs({
    required String employeeId,
    required bool notifications,
    required bool messages,
  }) async {
    final id = employeeId.trim();
    if (id.isEmpty) return false;
    try {
      await _users.doc(id).set({
        'notify_enabled': notifications,
        'notify_messages': messages,
      }, SetOptions(merge: true));
      return true;
    } on Object catch (error, stack) {
      debugPrint('Notification choices were not saved: $error\n$stack');
      return false;
    }
  }

  static bool _flagOn(Object? value) {
    if (value == null) return true;
    if (value is bool) return value;
    return '$value'.toLowerCase() != 'false';
  }

  static String get _deviceType {
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'ios',
      TargetPlatform.android => 'android',
      _ => 'android',
    };
  }
}
