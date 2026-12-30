import 'package:alpha_wmt/app_const.dart';
import 'package:alpha_wmt/data/firestore/office_directory.dart';
import 'package:alpha_wmt/ui/features/admin/punch_month.dart';
import 'package:flutter_test/flutter_test.dart';

PunchMark _in(DateTime at, {String note = ''}) {
  return PunchMark(
    employeeId: 'ACS02',
    name: 'Pranjal Mahajan',
    type: 'IN',
    at: at,
    note: note,
  );
}

PunchMark _out(DateTime at) {
  return PunchMark(
    employeeId: 'ACS02',
    name: 'Pranjal Mahajan',
    type: 'OUT',
    at: at,
  );
}

void main() {
  late int startHour;
  late int startMinute;
  late int buffer;

  setUp(() {
    startHour = AppConst.companyStartHour;
    startMinute = AppConst.companyStartMinute;
    buffer = AppConst.punchBufferMinutes;
    AppConst.companyStartHour = 10;
    AppConst.companyStartMinute = 0;
    AppConst.punchBufferMinutes = 0;
  });

  tearDown(() {
    AppConst.companyStartHour = startHour;
    AppConst.companyStartMinute = startMinute;
    AppConst.punchBufferMinutes = buffer;
  });

  final month = DateTime(2026, 12);
  final now = DateTime(2026, 12, 30, 16);

  test('this month counts present, late, leave, and hours', () {
    final summary = punchMonthOf(
      month: month,
      now: now,
      marks: [
        _in(DateTime(2026, 12, 1, 10)),
        _out(DateTime(2026, 12, 1, 19)),
        _in(DateTime(2026, 12, 2, 10, 40)),
        _out(DateTime(2026, 12, 2, 19)),
        _in(DateTime(2026, 12, 3, 10, 50), note: 'Late approval'),
        _out(DateTime(2026, 12, 3, 18)),
      ],
      statuses: [
        DayStatus(
          employeeId: 'ACS02',
          name: 'Pranjal Mahajan',
          kind: 'leave',
          day: DateTime(2026, 12, 4),
        ),
        DayStatus(
          employeeId: 'ACS02',
          name: 'Pranjal Mahajan',
          kind: 'wfh',
          day: DateTime(2026, 12, 7),
        ),
      ],
    );

    expect(summary.present, 2);
    expect(summary.late, 1);
    expect(summary.leave, 1);
    expect(summary.wfh, 1);
    expect(summary.lateDays, hasLength(1));
    expect(summary.lateDays.first.day, DateTime(2026, 12, 2));
    expect(
      summary.worked,
      const Duration(hours: 9) +
          const Duration(hours: 8, minutes: 20) +
          const Duration(hours: 7, minutes: 10),
    );
  });

  test('weekends and days still inside the on-time window stay unmarked', () {
    final summary = punchMonthOf(
      month: month,
      now: DateTime(2026, 12, 30, 9, 50),
      marks: const [],
      statuses: const [],
    );
    final saturday = summary.days.firstWhere(
      (day) => day.day == DateTime(2026, 12, 5),
    );
    final today = summary.days.firstWhere(
      (day) => day.day == DateTime(2026, 12, 30),
    );
    final monday = summary.days.firstWhere(
      (day) => day.day == DateTime(2026, 12, 28),
    );
    expect(saturday.mark, isNull);
    expect(today.mark, isNull);
    expect(monday.mark, PunchMonthMark.absent);
  });
}
