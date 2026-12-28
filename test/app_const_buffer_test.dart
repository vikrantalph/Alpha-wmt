import 'package:alpha_wmt/app_const.dart';
import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:cupertino_ui/cupertino_ui.dart' as cupertino;
import 'package:alpha_wmt/ui/core/session_scope.dart';
import 'package:alpha_wmt/ui/features/admin/admin_settings_view.dart';
import 'package:alpha_wmt/ui/session/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

  DateTime at(int hour, int minute, [int second = 0]) {
    return DateTime(2026, 12, 28, hour, minute, second);
  }

  group('zero buffer', () {
    test('10:00 is on time and 10:00:01 is late', () {
      expect(AppConst.arrivedLate(at(10, 0)), isFalse);
      expect(AppConst.arrivedLate(at(10, 0, 1)), isTrue);
    });

    test('punch in stays open through 10:15', () {
      expect(AppConst.punchInTooLate(at(10, 15)), isFalse);
      expect(AppConst.punchInTooLate(at(10, 15, 1)), isTrue);
    });
  });

  group('15 minute buffer', () {
    setUp(() {
      AppConst.punchBufferMinutes = 15;
    });

    test('10:15 is on time and 10:15:01 is late', () {
      expect(AppConst.arrivedLate(at(10, 15)), isFalse);
      expect(AppConst.arrivedLate(at(10, 15, 1)), isTrue);
    });

    test('punch in stays open through 10:30', () {
      expect(AppConst.punchInTooLate(at(10, 30)), isFalse);
      expect(AppConst.punchInTooLate(at(10, 30, 1)), isTrue);
    });
  });

  test('apply reads buffer minutes from company timing', () {
    AppConst.apply({
      'company_timing': {'start': '10:00', 'end': '19:00', 'buffer': 15},
    });
    expect(AppConst.punchBufferMinutes, 15);
  });

  testWidgets('admin settings shows buffer time and a timer picker', (
    tester,
  ) async {
    AppConst.punchBufferMinutes = 15;
    final session = SessionController();
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      SessionScope(
        controller: session,
        child: MaterialApp(
          theme: buildAlphaTheme(),
          home: Scaffold(body: AdminSettingsView(onSignOut: () {})),
        ),
      ),
    );

    expect(find.text('Buffer time'), findsOneWidget);
    expect(find.text('15 min'), findsOneWidget);
    expect(find.text('Projects'), findsNothing);

    await tester.tap(find.text('Buffer time'));
    await tester.pumpAndSettle();

    expect(find.text('BUFFER TIME'), findsOneWidget);
    expect(find.text('SET'), findsOneWidget);
    expect(find.text('0 hours'), findsNothing);
    expect(find.text('15 min'), findsWidgets);

    final picker = tester.getSize(find.byType(cupertino.CupertinoPicker));
    expect(picker.width, lessThanOrEqualTo(400));
  });
}
