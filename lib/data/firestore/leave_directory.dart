import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../ui/core/format.dart';
import 'office_directory.dart';

enum LeaveType { leave, casual, medical, wfh, unpaid, maternity }

enum LeaveStatus { pending, approved, rejected, cancelled }

extension LeaveTypeText on LeaveType {
  String get label => switch (this) {
    LeaveType.leave => 'Leave',
    LeaveType.casual => 'Casual leave',
    LeaveType.medical => 'Medical leave',
    LeaveType.wfh => 'Work from home',
    LeaveType.unpaid => 'Unpaid leave',
    LeaveType.maternity => 'Maternity leave',
  };

  /// The attendance mark written when this is approved.
  String get attendanceKind => this == LeaveType.wfh ? 'wfh' : 'leave';
}

extension LeaveStatusText on LeaveStatus {
  String get label => switch (this) {
    LeaveStatus.pending => 'Pending',
    LeaveStatus.approved => 'Approved',
    LeaveStatus.rejected => 'Rejected',
    LeaveStatus.cancelled => 'Cancelled',
  };
}

class LeaveRequest {
  const LeaveRequest({
    required this.id,
    required this.employeeId,
    required this.name,
    required this.type,
    required this.from,
    required this.to,
    required this.reason,
    required this.status,
    required this.appliedAt,
    this.decidedBy = '',
    this.decidedAt,
  });

  final String id;
  final String employeeId;
  final String name;
  final LeaveType type;
  final DateTime from;
  final DateTime to;
  final String reason;
  final LeaveStatus status;
  final DateTime appliedAt;
  final String decidedBy;
  final DateTime? decidedAt;

  int get days => dateOnly(to).difference(dateOnly(from)).inDays + 1;

  bool get open =>
      status == LeaveStatus.pending || status == LeaveStatus.approved;

  bool overlaps(DateTime start, DateTime end) =>
      !dateOnly(start).isAfter(dateOnly(to)) &&
      !dateOnly(end).isBefore(dateOnly(from));
}

class LeaveBalance {
  const LeaveBalance({
    required this.employeeId,
    required this.name,
    required this.casualTotal,
    required this.medicalTotal,
    required this.casualUsed,
    required this.medicalUsed,
    required this.casualPending,
    required this.medicalPending,
  });

  final String employeeId;
  final String name;
  final int casualTotal;
  final int medicalTotal;
  final int casualUsed;
  final int medicalUsed;
  final int casualPending;
  final int medicalPending;

  int get casualLeft => (casualTotal - casualUsed).clamp(0, casualTotal);
  int get medicalLeft => (medicalTotal - medicalUsed).clamp(0, medicalTotal);

  int get casualAvailable =>
      (casualTotal - casualUsed - casualPending).clamp(0, casualTotal);
  int get medicalAvailable =>
      (medicalTotal - medicalUsed - medicalPending).clamp(0, medicalTotal);

  Map<String, Object> toFields() => {
    'casual_leave_total': casualTotal,
    'medical_leave_total': medicalTotal,
    'casual_leave_used': casualUsed,
    'medical_leave_used': medicalUsed,
    'casual_leave_left': casualLeft,
    'medical_leave_left': medicalLeft,
  };
}

class LeaveDirectory {
  static final _requests = FirebaseFirestore.instance.collection(
    'leave_request',
  );

  /// Maternity leave always runs this many days from its first day.
  static const maternityDays = 180;

  /// Casual leave given to every user and team lead.
  static const casualAllowance = 8;

  /// Medical leave given to every user and team lead.
  static const medicalAllowance = 12;

  static final _users = FirebaseFirestore.instance.collection('user');

  /// Casual leave includes the older requests saved as `leave`.
  static bool isCasual(LeaveType type) =>
      type == LeaveType.casual || type == LeaveType.leave;

  static bool isMedical(LeaveType type) => type == LeaveType.medical;

  static int _daysOf(
    Iterable<LeaveRequest> requests,
    bool Function(LeaveType type) matches, {
    required bool includePending,
  }) {
    var total = 0;
    for (final item in requests) {
      if (!matches(item.type)) continue;
      final counted =
          item.status == LeaveStatus.approved ||
          (includePending && item.status == LeaveStatus.pending);
      if (counted) total += item.days;
    }
    return total;
  }

  static LeaveBalance balanceOf(
    String employeeId,
    String name,
    Iterable<LeaveRequest> requests, {
    Map<String, dynamic>? stored,
  }) {
    final casualTotal =
        (stored?['casual_leave_total'] as num?)?.toInt() ?? casualAllowance;
    final medicalTotal =
        (stored?['medical_leave_total'] as num?)?.toInt() ?? medicalAllowance;
    final casualUsed = _daysOf(requests, isCasual, includePending: false);
    final medicalUsed = _daysOf(requests, isMedical, includePending: false);
    final casualPending =
        _daysOf(requests, isCasual, includePending: true) - casualUsed;
    final medicalPending =
        _daysOf(requests, isMedical, includePending: true) - medicalUsed;
    return LeaveBalance(
      employeeId: employeeId,
      name: name,
      casualTotal: casualTotal,
      medicalTotal: medicalTotal,
      casualUsed: casualUsed,
      medicalUsed: medicalUsed,
      casualPending: casualPending,
      medicalPending: medicalPending,
    );
  }

  /// Writes the leave allowance and the remaining days on each `user` document.
  static Future<Map<String, LeaveBalance>> syncBalances(
    List<LeaveRequest> requests,
  ) async {
    final balances = <String, LeaveBalance>{};
    try {
      final users = await _users.get();
      final byPerson = <String, List<LeaveRequest>>{};
      for (final request in requests) {
        byPerson
            .putIfAbsent(request.employeeId.trim().toUpperCase(), () => [])
            .add(request);
      }
      final batch = FirebaseFirestore.instance.batch();
      var writes = 0;
      for (final doc in users.docs) {
        final data = doc.data();
        final id = (data['employee_id'] ?? doc.id)
            .toString()
            .trim()
            .toUpperCase();
        if (id.isEmpty) continue;
        final first = data['first_name']?.toString().trim() ?? '';
        final last = data['last_name']?.toString().trim() ?? '';
        final name = '$first $last'.trim();
        final balance = balanceOf(
          id,
          name.isEmpty ? id : name,
          byPerson[id] ?? const [],
          stored: data,
        );
        balances[id] = balance;
        final fields = balance.toFields();
        final changed = fields.entries.any(
          (entry) => data[entry.key] != entry.value,
        );
        if (!changed) continue;
        batch.set(doc.reference, fields, SetOptions(merge: true));
        writes++;
      }
      if (writes > 0) await batch.commit();
    } on Object catch (error, stack) {
      debugPrint('Leave balances were not saved: $error\n$stack');
    }
    return balances;
  }

  /// Reads the remaining leave saved on each `user` document from the server.
  static Future<List<LeaveBalance>?> storedBalances() async {
    try {
      QuerySnapshot<Map<String, dynamic>> users;
      try {
        users = await _users.get(const GetOptions(source: Source.server));
      } on Object {
        // Offline: show the leave balances saved on this device.
        users = await _users.get(const GetOptions(source: Source.cache));
      }
      final balances = <LeaveBalance>[];
      for (final doc in users.docs) {
        final data = doc.data();
        final id = (data['employee_id'] ?? doc.id)
            .toString()
            .trim()
            .toUpperCase();
        if (id.isEmpty) continue;
        final first = data['first_name']?.toString().trim() ?? '';
        final last = data['last_name']?.toString().trim() ?? '';
        final name = '$first $last'.trim();
        int number(String key, int fallback) {
          final value = data[key];
          if (value is num) return value.toInt();
          return int.tryParse(value?.toString() ?? '') ?? fallback;
        }

        final casualTotal = number('casual_leave_total', casualAllowance);
        final medicalTotal = number('medical_leave_total', medicalAllowance);
        final casualLeft = number('casual_leave_left', casualTotal);
        final medicalLeft = number('medical_leave_left', medicalTotal);
        balances.add(
          LeaveBalance(
            employeeId: id,
            name: name.isEmpty ? id : name,
            casualTotal: casualTotal,
            medicalTotal: medicalTotal,
            casualUsed: number(
              'casual_leave_used',
              casualTotal - casualLeft,
            ).clamp(0, casualTotal),
            medicalUsed: number(
              'medical_leave_used',
              medicalTotal - medicalLeft,
            ).clamp(0, medicalTotal),
            casualPending: 0,
            medicalPending: 0,
          ),
        );
      }
      balances.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      return balances;
    } on Object catch (error, stack) {
      debugPrint('Left leaves were not read from the server: $error\n$stack');
      return null;
    }
  }

  /// Balance for this person, read from their `user` document and requests.
  /// The balance is still returned when saving it fails.
  static Future<LeaveBalance> syncPerson(
    String employeeId, {
    List<LeaveRequest>? knownRequests,
  }) async {
    final id = employeeId.trim().toUpperCase();
    final requests = knownRequests ?? await mine(id);
    Map<String, dynamic> data = const {};
    DocumentReference<Map<String, dynamic>>? ref;
    try {
      ref = _users.doc(id.isEmpty ? '_' : id);
      final doc = await ref.get();
      data = doc.data() ?? const <String, dynamic>{};
    } on Object catch (error, stack) {
      debugPrint('Leave balance was not read: $error\n$stack');
    }
    final first = data['first_name']?.toString().trim() ?? '';
    final last = data['last_name']?.toString().trim() ?? '';
    final name = '$first $last'.trim();

    if (requests == null) {
      int stored(String key, int fallback) =>
          (data[key] as num?)?.toInt() ?? fallback;
      final casualTotal = stored('casual_leave_total', casualAllowance);
      final medicalTotal = stored('medical_leave_total', medicalAllowance);
      final casualUsed = stored(
        'casual_leave_used',
        casualTotal - stored('casual_leave_left', casualTotal),
      );
      final medicalUsed = stored(
        'medical_leave_used',
        medicalTotal - stored('medical_leave_left', medicalTotal),
      );
      return LeaveBalance(
        employeeId: id,
        name: name.isEmpty ? id : name,
        casualTotal: casualTotal,
        medicalTotal: medicalTotal,
        casualUsed: casualUsed.clamp(0, casualTotal),
        medicalUsed: medicalUsed.clamp(0, medicalTotal),
        casualPending: 0,
        medicalPending: 0,
      );
    }

    final balance = balanceOf(
      id,
      name.isEmpty ? id : name,
      requests,
      stored: data,
    );
    if (id.isNotEmpty && ref != null) {
      try {
        final fields = balance.toFields();
        if (fields.entries.any((entry) => data[entry.key] != entry.value)) {
          await ref.set(fields, SetOptions(merge: true));
        }
      } on Object catch (error, stack) {
        debugPrint('Leave balance was not saved: $error\n$stack');
      }
    }
    return balance;
  }

  /// Longest leave, work from home, or unpaid leave in one request.
  static const maxDays = 62;

  /// Saves a pending request. Returns an error, or null when it was saved.
  static Future<String?> apply({
    required String employeeId,
    required String name,
    required LeaveType type,
    required DateTime from,
    required DateTime to,
    required String reason,
    required List<LeaveRequest> existing,
  }) async {
    final id = employeeId.trim().toUpperCase();
    if (id.isEmpty) return 'Sign in again.';
    final start = dateOnly(from);
    final end = dateOnly(to);
    if (end.isBefore(start)) return 'The last day is before the first day.';
    if (start.isBefore(dateOnly(DateTime.now()))) {
      return 'Pick today or a later day.';
    }
    final days = end.difference(start).inDays + 1;
    if (type != LeaveType.maternity && days > maxDays) {
      return 'Pick $maxDays days or fewer.';
    }
    if (reason.trim().isEmpty) return 'Add a reason.';
    for (final item in existing) {
      if (item.open && item.overlaps(start, end)) {
        return 'You already applied for some of these days.';
      }
    }
    if (isCasual(type) || isMedical(type)) {
      final balance = balanceOf(id, name, existing);
      final available = isCasual(type)
          ? balance.casualAvailable
          : balance.medicalAvailable;
      if (days > available) {
        final label = isCasual(type) ? 'casual' : 'medical';
        return available == 0
            ? 'No $label leave is left.'
            : 'Only ${_daysLabel(available)} of $label leave is left.';
      }
    }
    try {
      await _requests.add({
        'employee_id': id,
        'name': name.trim(),
        'type': type.name,
        'from': _dayKey(start),
        'to': _dayKey(end),
        'reason': reason.trim(),
        'status': LeaveStatus.pending.name,
        'applied_at': DateTime.now().toIso8601String(),
        'created_at': FieldValue.serverTimestamp(),
      });
      await syncPerson(id);
      return null;
    } on Object catch (error, stack) {
      debugPrint('Leave was not applied: $error\n$stack');
      return 'The request was not sent.';
    }
  }

  /// One person's requests, newest first.
  static Future<List<LeaveRequest>?> mine(String employeeId) async {
    final id = employeeId.trim().toUpperCase();
    if (id.isEmpty) return const [];
    try {
      final snap = await _requests.where('employee_id', isEqualTo: id).get();
      return _sorted([
        for (final doc in snap.docs) ?_requestOf(doc.id, doc.data()),
      ]);
    } on Object catch (error, stack) {
      debugPrint('Leaves were not read: $error\n$stack');
      return null;
    }
  }

  /// Every request in the studio, newest first.
  static Future<List<LeaveRequest>?> everyone({int limit = 400}) async {
    try {
      final snap = await _requests
          .orderBy('applied_at', descending: true)
          .limit(limit)
          .get();
      return _sorted([
        for (final doc in snap.docs) ?_requestOf(doc.id, doc.data()),
      ]);
    } on Object catch (error, stack) {
      debugPrint('Leaves were not read: $error\n$stack');
      return null;
    }
  }

  /// Approves [request] and marks its days on attendance.
  static Future<String?> approve(
    LeaveRequest request, {
    required String by,
  }) async {
    if (isCasual(request.type) || isMedical(request.type)) {
      final requests = await mine(request.employeeId);
      if (requests != null) {
        final approved = requests.where(
          (item) =>
              item.id != request.id && item.status == LeaveStatus.approved,
        );
        final balance = balanceOf(request.employeeId, request.name, approved);
        final left = isCasual(request.type)
            ? balance.casualLeft
            : balance.medicalLeft;
        if (request.days > left) {
          final label = isCasual(request.type) ? 'casual' : 'medical';
          return '${request.name} has only ${_daysLabel(left)} of $label leave left.';
        }
      }
    }
    final marked = await OfficeDirectory.saveStatus(
      employeeId: request.employeeId,
      name: request.name,
      kind: request.type.attendanceKind,
      from: request.from,
      to: request.to,
      maxDays: maternityDays,
    );
    if (!marked) return 'Attendance was not marked.';
    return _setStatus(request, LeaveStatus.approved, by: by);
  }

  static Future<String?> reject(LeaveRequest request, {required String by}) {
    return _setStatus(request, LeaveStatus.rejected, by: by);
  }

  /// Withdraws a request. Approved days are taken off attendance.
  static Future<String?> cancel(
    LeaveRequest request, {
    required String by,
  }) async {
    if (request.status == LeaveStatus.approved) {
      final cleared = await OfficeDirectory.clearStatus(
        employeeId: request.employeeId,
        from: request.from,
        to: request.to,
        maxDays: maternityDays,
      );
      if (!cleared) return 'Attendance was not cleared.';
    }
    return _setStatus(request, LeaveStatus.cancelled, by: by);
  }

  static Future<String?> _setStatus(
    LeaveRequest request,
    LeaveStatus status, {
    required String by,
  }) async {
    try {
      await _requests.doc(request.id).update({
        'status': status.name,
        'decided_by': by.trim(),
        'decided_at': DateTime.now().toIso8601String(),
      });
      await syncPerson(request.employeeId);
      return null;
    } on Object catch (error, stack) {
      debugPrint('Leave was not updated: $error\n$stack');
      return 'The request was not updated.';
    }
  }

  static List<LeaveRequest> _sorted(List<LeaveRequest> items) {
    return items..sort((a, b) => b.appliedAt.compareTo(a.appliedAt));
  }

  static LeaveRequest? _requestOf(String id, Map<String, dynamic> data) {
    final from = _dayOf(data['from']?.toString() ?? '');
    final to = _dayOf(data['to']?.toString() ?? '');
    final employeeId = data['employee_id']?.toString().trim() ?? '';
    if (from == null || to == null || employeeId.isEmpty) return null;
    final name = data['name']?.toString().trim() ?? '';
    return LeaveRequest(
      id: id,
      employeeId: employeeId,
      name: name.isEmpty ? employeeId : name,
      type: LeaveType.values.firstWhere(
        (item) => item.name == data['type'],
        orElse: () => LeaveType.leave,
      ),
      from: from,
      to: to,
      reason: data['reason']?.toString() ?? '',
      status: LeaveStatus.values.firstWhere(
        (item) => item.name == data['status'],
        orElse: () => LeaveStatus.pending,
      ),
      appliedAt:
          DateTime.tryParse('${data['applied_at']}') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      decidedBy: data['decided_by']?.toString() ?? '',
      decidedAt: DateTime.tryParse('${data['decided_at']}'),
    );
  }

  static String _daysLabel(int count) => count == 1 ? '1 day' : '$count days';

  static String _dayKey(DateTime day) {
    final month = day.month.toString().padLeft(2, '0');
    final number = day.day.toString().padLeft(2, '0');
    return '${day.year}-$month-$number';
  }

  static DateTime? _dayOf(String raw) {
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    return DateTime(year, month, day);
  }
}
