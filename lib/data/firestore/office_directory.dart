import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../domain/models/workforce.dart';
import '../../ui/core/format.dart';
import 'user_directory.dart';

class OfficePerson {
  const OfficePerson({
    required this.employeeId,
    required this.name,
    required this.blocked,
    required this.deviceLocked,
    this.mockLocation = false,
    this.department = '',
  });

  final String employeeId;
  final String name;
  final bool blocked;
  final bool deviceLocked;
  final bool mockLocation;
  final String department;
}

class PunchMark {
  const PunchMark({
    required this.employeeId,
    required this.name,
    required this.type,
    required this.at,
    this.note = '',
  });

  final String employeeId;
  final String name;
  final String type;
  final DateTime at;
  final String note;
}

class DayStatus {
  const DayStatus({
    required this.employeeId,
    required this.name,
    required this.kind,
    required this.day,
  });

  final String employeeId;
  final String name;

  /// `leave` or `wfh`.
  final String kind;
  final DateTime day;

  bool get isLeave => kind == 'leave';

  bool get isWfh => kind == 'wfh';
}

/// Why punch in is closed, when today is leave or work from home.
String? punchCoverMessage(String? kind) {
  return switch (kind) {
    'leave' => 'You are on leave today. Punch in is closed.',
    'wfh' => 'You are working from home today. Punch in is closed.',
    _ => null,
  };
}

class OfficeTask {
  const OfficeTask({required this.employeeId, required this.task});

  final String employeeId;
  final WorkTask task;
}

class OfficeDirectory {
  static final _users = FirebaseFirestore.instance.collection('user');
  static final _punches = FirebaseFirestore.instance.collection('punch');
  static final _tasks = FirebaseFirestore.instance.collection('task');
  static final _attendance = FirebaseFirestore.instance.collection(
    'attendance',
  );

  static Future<List<OfficePerson>?> people() async {
    try {
      final snapshot = await _users.get();
      final people = <OfficePerson>[];
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final id = (data['employee_id'] ?? doc.id).toString().trim();
        if (id.isEmpty) continue;
        final first = data['first_name']?.toString().trim() ?? '';
        final last = data['last_name']?.toString().trim() ?? '';
        final name = '$first $last'.trim();
        final locked = data['last_login_device_time'];
        people.add(
          OfficePerson(
            employeeId: id,
            name: name.isEmpty ? id : name,
            blocked: data['blocked'] == true,
            deviceLocked: locked != null && locked.toString().trim().isNotEmpty,
            mockLocation: UserDirectory.mockLocked(data),
            department: data['department']?.toString().trim() ?? '',
          ),
        );
      }
      people.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      return people;
    } on Object catch (error, stack) {
      debugPrint('People were not read: $error\n$stack');
      return null;
    }
  }

  static Future<List<PunchMark>?> punches(DateTime start, DateTime end) async {
    try {
      final snapshot = await _punches
          .where('punched_at', isGreaterThanOrEqualTo: start.toIso8601String())
          .where('punched_at', isLessThan: end.toIso8601String())
          .get();
      final marks = <PunchMark>[];
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final at = DateTime.tryParse('${data['punched_at']}');
        final id = data['employee_id']?.toString().trim() ?? '';
        if (at == null || id.isEmpty) continue;
        final first = data['first_name']?.toString().trim() ?? '';
        final last = data['last_name']?.toString().trim() ?? '';
        final name = '$first $last'.trim();
        marks.add(
          PunchMark(
            employeeId: id,
            name: name.isEmpty ? id : name,
            type: data['type']?.toString() ?? '',
            at: at,
            note: data['note']?.toString().trim() ?? '',
          ),
        );
      }
      return marks;
    } on Object catch (error, stack) {
      debugPrint('Punches were not read: $error\n$stack');
      return null;
    }
  }

  static Future<List<DayStatus>> statuses(DateTime start, DateTime end) async {
    try {
      final snapshot = await _attendance
          .where('day', isGreaterThanOrEqualTo: _dayKey(start))
          .where('day', isLessThan: _dayKey(end))
          .get();
      final rows = <DayStatus>[];
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final day = _dayOf(data['day']?.toString() ?? '');
        final id = data['employee_id']?.toString().trim() ?? '';
        final kind = data['kind']?.toString().trim().toLowerCase() ?? '';
        if (day == null || id.isEmpty) continue;
        if (kind != 'leave' && kind != 'wfh') continue;
        final name = data['name']?.toString().trim() ?? '';
        rows.add(
          DayStatus(
            employeeId: id,
            name: name.isEmpty ? id : name,
            kind: kind,
            day: day,
          ),
        );
      }
      return rows;
    } on Object catch (error, stack) {
      debugPrint('Attendance was not read: $error\n$stack');
      return const [];
    }
  }

  static Future<String?> coverOn(String employeeId, DateTime day) async {
    final raw = employeeId.trim();
    final id = raw.toUpperCase();
    if (id.isEmpty) return null;
    final start = dateOnly(day);
    final own = await _coverOnUser(raw, start);
    if (own != null) return own;
    final rows = await statuses(start, start.add(const Duration(days: 1)));
    for (final row in rows) {
      if (row.employeeId.trim().toUpperCase() == id) return row.kind;
    }
    return null;
  }

  static Future<String?> _coverOnUser(String employeeId, DateTime day) async {
    try {
      final doc = await _users.doc(employeeId).get();
      final cover = doc.data()?['day_cover'];
      if (cover is! Map) return null;
      final kind = cover[_dayKey(day)]?.toString().trim().toLowerCase() ?? '';
      if (kind == 'leave' || kind == 'wfh') return kind;
      return null;
    } on Object catch (error, stack) {
      debugPrint('Cover was not read: $error\n$stack');
      return null;
    }
  }

  static Future<void> _mirrorCover(
    String employeeId,
    List<DateTime> days,
    String? kind,
  ) async {
    try {
      await _users.doc(employeeId).update({
        for (final day in days)
          FieldPath(['day_cover', _dayKey(day)]): kind ?? FieldValue.delete(),
      });
    } on Object catch (error, stack) {
      debugPrint('Cover was not copied to the user: $error\n$stack');
    }
  }

  /// Writes [kind] (`leave` or `wfh`) for each day from [from] through [to].
  static Future<bool> saveStatus({
    required String employeeId,
    required String name,
    required String kind,
    required DateTime from,
    required DateTime to,
    int maxDays = 62,
  }) async {
    final id = employeeId.trim();
    final mark = kind.trim().toLowerCase();
    if (id.isEmpty || (mark != 'leave' && mark != 'wfh')) return false;
    final days = _span(from, to, maxDays: maxDays);
    if (days == null) return false;
    try {
      final batch = FirebaseFirestore.instance.batch();
      for (final day in days) {
        batch.set(_attendance.doc(_statusId(id, day)), {
          'employee_id': id,
          'name': name.trim(),
          'kind': mark,
          'day': _dayKey(day),
          'created_at': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      await _mirrorCover(id, days, mark);
      return true;
    } on Object catch (error, stack) {
      debugPrint('Attendance was not saved: $error\n$stack');
      return false;
    }
  }

  static Future<bool> clearStatus({
    required String employeeId,
    required DateTime from,
    required DateTime to,
    int maxDays = 62,
  }) async {
    final id = employeeId.trim();
    if (id.isEmpty) return false;
    final days = _span(from, to, maxDays: maxDays);
    if (days == null) return false;
    try {
      final batch = FirebaseFirestore.instance.batch();
      for (final day in days) {
        batch.delete(_attendance.doc(_statusId(id, day)));
      }
      await batch.commit();
      await _mirrorCover(id, days, null);
      return true;
    } on Object catch (error, stack) {
      debugPrint('Attendance was not cleared: $error\n$stack');
      return false;
    }
  }

  static String _dayKey(DateTime day) {
    final date = dateOnly(day);
    final month = date.month.toString().padLeft(2, '0');
    final number = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$number';
  }

  static DateTime? _dayOf(String raw) {
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    return DateTime(year, month, day);
  }

  static String _statusId(String employeeId, DateTime day) {
    return '${employeeId.trim().toUpperCase()}_${_dayKey(day)}';
  }

  static List<DateTime>? _span(DateTime from, DateTime to, {int maxDays = 62}) {
    var start = dateOnly(from);
    var end = dateOnly(to);
    if (end.isBefore(start)) {
      final swap = start;
      start = end;
      end = swap;
    }
    final count = end.difference(start).inDays + 1;
    if (count < 1 || count > maxDays) return null;
    return [for (var i = 0; i < count; i++) start.add(Duration(days: i))];
  }

  static Future<List<OfficeTask>?> tasks() async {
    try {
      final snapshot = await _tasks.get();
      final tasks = <OfficeTask>[];
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final task = _taskOf(data);
        final id = data['employee_id']?.toString().trim() ?? '';
        if (task == null || id.isEmpty) continue;
        tasks.add(OfficeTask(employeeId: id, task: task));
      }
      return tasks;
    } on Object catch (error, stack) {
      debugPrint('Office tasks were not read: $error\n$stack');
      return null;
    }
  }

  static List<Shift> pairShifts(List<PunchMark> marks) {
    final ordered = [...marks]..sort((a, b) => a.at.compareTo(b.at));
    final shifts = <Shift>[];
    DateTime? open;
    var openNote = '';
    for (final mark in ordered) {
      final type = mark.type.trim().toUpperCase();
      if (type == 'IN') {
        // A repeated punch in while already in is the same shift.
        if (open != null) continue;
        open = mark.at;
        openNote = mark.note;
      } else if (type == 'OUT' && open != null) {
        shifts.add(Shift(start: open, end: mark.at, note: openNote));
        open = null;
        openNote = '';
      }
    }
    if (open != null) shifts.add(Shift(start: open, note: openNote));
    return shifts;
  }

  static Duration worked(List<Shift> shifts, DateTime now) {
    var total = Duration.zero;
    for (final shift in shifts) {
      if (shift.end != null) {
        total += shift.elapsedAt(now);
      } else if (isSameDay(shift.start, now)) {
        final span = now.difference(shift.start);
        if (!span.isNegative) total += span;
      }
    }
    return total;
  }

  static WorkTask? _taskOf(Map<String, dynamic> data) {
    final id = data['id']?.toString() ?? '';
    final title = data['title']?.toString() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    final onDate = DateTime.tryParse('${data['on_date']}');
    final createdOn = DateTime.tryParse('${data['created_on']}');
    final raw = data['comments'];
    return WorkTask(
      id: id,
      title: title,
      comments: [
        if (raw is List)
          for (final item in raw)
            if (item is Map && '${item['body'] ?? ''}'.trim().isNotEmpty)
              TaskComment(
                author: item['author']?.toString() ?? '',
                body: item['body'].toString(),
              ),
      ],
      detail: data['detail']?.toString() ?? '',
      lane: data['lane']?.toString() ?? '',
      assignee: data['assignee']?.toString() ?? '',
      timeLabel: data['time_label']?.toString() ?? '',
      priority: switch (data['priority']?.toString()) {
        'high' => TaskPriority.high,
        'low' => TaskPriority.low,
        _ => TaskPriority.normal,
      },
      today: data['today'] == true,
      done: data['done'] == true,
      status: taskStatusOf(data['status'], done: data['done'] == true),
      completedOn: DateTime.tryParse('${data['completed_on']}'),
      pendingReason: () {
        final reason = data['pending_reason']?.toString().trim() ?? '';
        return reason.isEmpty ? null : reason;
      }(),
      onDate: onDate,
      createdOn: createdOn,
      project: () {
        final name = data['project']?.toString().trim() ?? '';
        return name.isEmpty ? null : name;
      }(),
      assignedBy: () {
        final name = data['assigned_by']?.toString().trim() ?? '';
        return name.isEmpty ? null : name;
      }(),
      assignedById: () {
        final id = data['assigned_by_id']?.toString().trim() ?? '';
        return id.isEmpty ? null : id.toUpperCase();
      }(),
    );
  }
}
