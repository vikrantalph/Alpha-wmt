import '../../../app_const.dart';
import '../../../data/firestore/office_directory.dart';
import '../../core/format.dart';

enum PunchMonthMark { present, late, absent, leave, wfh }

class PunchMonthDay {
  const PunchMonthDay({
    required this.day,
    required this.mark,
    this.firstIn,
    this.worked = Duration.zero,
  });

  final DateTime day;
  final PunchMonthMark? mark;
  final DateTime? firstIn;
  final Duration worked;
}

class PunchMonthSummary {
  const PunchMonthSummary({
    required this.days,
    required this.present,
    required this.late,
    required this.absent,
    required this.leave,
    required this.wfh,
    required this.worked,
  });

  final List<PunchMonthDay> days;
  final int present;
  final int late;
  final int absent;
  final int leave;
  final int wfh;
  final Duration worked;

  List<PunchMonthDay> get lateDays => [
    for (final day in days)
      if (day.mark == PunchMonthMark.late) day,
  ];
}

/// This month's attendance for one person, using the same marks as the sheet.
PunchMonthSummary punchMonthOf({
  required DateTime month,
  required DateTime now,
  required List<PunchMark> marks,
  required List<DayStatus> statuses,
}) {
  final start = DateTime(month.year, month.month);
  final dayCount = DateTime(month.year, month.month + 1, 0).day;
  final cover = <int, String>{};
  for (final status in statuses) {
    if (status.day.year != start.year || status.day.month != start.month) {
      continue;
    }
    cover[status.day.day] = status.kind;
  }
  final days = <PunchMonthDay>[];
  var present = 0;
  var late = 0;
  var absent = 0;
  var leave = 0;
  var wfh = 0;
  var worked = Duration.zero;
  for (var day = 1; day <= dayCount; day++) {
    final date = DateTime(start.year, start.month, day);
    final onDay = [
      for (final mark in marks)
        if (isSameDay(mark.at, date)) mark,
    ];
    final shifts = OfficeDirectory.pairShifts(onDay);
    final dayWorked = OfficeDirectory.worked(shifts, now);
    worked += dayWorked;
    DateTime? firstIn;
    for (final shift in shifts) {
      firstIn = shift.start;
      break;
    }
    final mark = _markOn(onDay, cover[day], date, now);
    switch (mark) {
      case PunchMonthMark.present:
        present += 1;
      case PunchMonthMark.late:
        late += 1;
      case PunchMonthMark.absent:
        absent += 1;
      case PunchMonthMark.leave:
        leave += 1;
      case PunchMonthMark.wfh:
        wfh += 1;
      case null:
        break;
    }
    days.add(
      PunchMonthDay(
        day: date,
        mark: mark,
        firstIn: firstIn,
        worked: dayWorked,
      ),
    );
  }
  return PunchMonthSummary(
    days: days,
    present: present,
    late: late,
    absent: absent,
    leave: leave,
    wfh: wfh,
    worked: worked,
  );
}

PunchMonthMark? _markOn(
  List<PunchMark> marks,
  String? status,
  DateTime day,
  DateTime now,
) {
  if (status == 'wfh') return PunchMonthMark.wfh;
  if (status == 'leave') return PunchMonthMark.leave;
  if (marks.any(_isWfh)) return PunchMonthMark.wfh;
  if (marks.any(_isLeave)) return PunchMonthMark.leave;
  if (marks.isNotEmpty) {
    final ordered = [...marks]..sort((a, b) => a.at.compareTo(b.at));
    PunchMark? firstIn;
    for (final mark in ordered) {
      if (mark.type.trim().toUpperCase() == 'IN') {
        firstIn = mark;
        break;
      }
    }
    final at = firstIn?.at ?? ordered.first.at;
    if (_lateApproval(firstIn?.note ?? '')) return PunchMonthMark.present;
    return AppConst.arrivedLate(at)
        ? PunchMonthMark.late
        : PunchMonthMark.present;
  }
  final date = dateOnly(day);
  final today = dateOnly(now);
  if (date.isAfter(today) || _weekend(day)) return null;
  if (date == today && now.isBefore(AppConst.onTimeUntil(now))) return null;
  return PunchMonthMark.absent;
}

bool _lateApproval(String note) => note.trim().toLowerCase() == 'late approval';

bool _isWfh(PunchMark mark) {
  final type = mark.type.trim().toLowerCase();
  final note = mark.note.trim().toLowerCase();
  return type == 'wfh' ||
      note.contains('wfh') ||
      note.contains('work from home');
}

bool _isLeave(PunchMark mark) {
  final type = mark.type.trim().toLowerCase();
  final note = mark.note.trim().toLowerCase();
  return type == 'leave' ||
      type == 'lv' ||
      note == 'leave' ||
      note == 'sick' ||
      note == 'shoot' ||
      note == 'off' ||
      note.contains('on leave');
}

bool _weekend(DateTime day) {
  return day.weekday == DateTime.saturday || day.weekday == DateTime.sunday;
}
