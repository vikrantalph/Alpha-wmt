import 'package:alpha_wmt/app.dart';
import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('splash shows the agency mark', (tester) async {
    await tester.pumpWidget(const AlphaWorkforceApp());
    await tester.pump(const Duration(milliseconds: 1600));

    expect(find.text('THE ALPHA AGENCY'), findsOneWidget);
    expect(find.text('WORKFORCE'), findsOneWidget);
  });

  testWidgets('floor opens on the punch control', (tester) async {
    await tester.pumpWidget(const AlphaWorkforceApp());
    await tester.pump(AlphaMotion.splash);
    await tester.pump();
    await tester.pump(AlphaMotion.fade);
    await tester.pump();

    expect(find.text('EMPLOYEE ID'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'AA01');
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'AA01',
    );
    await tester.ensureVisible(find.text('CONTINUE'));
    await tester.tap(find.text('CONTINUE'));
    await tester.pump();
    await tester.pump(AlphaMotion.fade);
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('PUNCH IN'), findsOneWidget);
    expect(find.text('Tasks'), findsNothing);
    expect(find.text('Time'), findsNothing);
    expect(find.text('You'), findsNothing);
  });

  // Tasks, time, and you are paused, so these screens are not on the shell.
  /*
  testWidgets('screen headers stay put while the body scrolls', (tester) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const AlphaWorkforceApp());
    await tester.pump(AlphaMotion.splash);
    await tester.pump();
    await tester.pump(AlphaMotion.fade);
    await tester.pump(const Duration(milliseconds: 50));

    final mark = find.descendant(
      of: find.byType(HomeView),
      matching: find.text('THE ALPHA AGENCY'),
    );
    final masthead = tester.getTopLeft(mark).dy;
    final greeting = find.text(greetingFor(DateTime.now()));
    final greetingBefore = tester.getTopLeft(greeting).dy;

    await tester.drag(_verticalScroll, const Offset(0, -280));
    await tester.pump();

    expect(tester.getTopLeft(mark).dy, masthead);
    expect(tester.getTopLeft(greeting).dy, lessThan(greetingBefore));

    await tester.tap(find.text('Tasks'));
    await tester.pump();
    await tester.pump(AlphaMotion.fade);
    await tester.pump(const Duration(milliseconds: 50));

    final dailyBox = tester.getTopLeft(find.text('DAILY'));
    final daily = dailyBox.dy;
    final add = tester.getTopLeft(find.text('NEW')).dy;
    await tester.drag(_verticalScroll, const Offset(0, -240));
    await tester.pump();
    expect(tester.getTopLeft(find.text('DAILY')).dy, daily);
    expect(tester.getTopLeft(find.text('NEW')).dy, add);

    await tester.tap(find.text('Time'));
    await tester.pump();
    await tester.pump(AlphaMotion.fade);
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.getTopLeft(find.text('THIS WEEK')).dx, dailyBox.dx);
    final week = tester.getTopLeft(find.text('THIS WEEK')).dy;
    await tester.drag(_verticalScroll, const Offset(0, -200));
    await tester.pump();
    expect(tester.getTopLeft(find.text('THIS WEEK')).dy, week);

    await tester.tap(find.text('You'));
    await tester.pump();
    await tester.pump(AlphaMotion.fade);
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.getTopLeft(find.text('STUDIO')).dx, dailyBox.dx);
    final youTitle = find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          widget.data == 'You' &&
          widget.style?.fontSize == 48,
    );
    expect(tester.getTopLeft(youTitle).dx, dailyBox.dx);
    final studio = tester.getTopLeft(find.text('STUDIO')).dy;
    await tester.drag(_verticalScroll, const Offset(0, -200));
    await tester.pump();
    expect(tester.getTopLeft(find.text('STUDIO')).dy, studio);
  });

  testWidgets('new task field is three lines', (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const AlphaWorkforceApp());
    await tester.pump(AlphaMotion.splash);
    await tester.pump();
    await tester.pump(AlphaMotion.fade);
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Tasks'));
    await tester.pump();
    await tester.pump(AlphaMotion.fade);
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('NEW'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.minLines, 3);
    expect(field.maxLines, 3);
    expect(field.keyboardType, TextInputType.multiline);
  });

  testWidgets('month calendar adds and removes a note', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const AlphaWorkforceApp());
    await tester.pump(AlphaMotion.splash);
    await tester.pump();
    await tester.pump(AlphaMotion.fade);
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Time'));
    await tester.pump();
    await tester.pump(AlphaMotion.fade);
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Month'));
    await tester.pump();

    expect(find.text('MON'), findsOneWidget);
    expect(find.text('Add note'), findsOneWidget);
    expect(find.text('Add task'), findsOneWidget);
    expect(find.text('Lifestyle shoot shot list'), findsOneWidget);

    await tester.ensureVisible(find.text('Add note'));
    await tester.tap(find.text('Add note'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.enterText(find.byType(TextField), 'Call sheet');
    await tester.pump();
    await tester.tap(find.text('Add note').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Call sheet'), findsOneWidget);

    await tester.ensureVisible(find.text('Call sheet'));
    final remove = find.descendant(
      of: find
          .ancestor(
            of: find.text('Call sheet'),
            matching: find.byType(Container),
          )
          .first,
      matching: find.text('Remove'),
    );
    await tester.tap(remove);
    await tester.pump();

    expect(find.text('Call sheet'), findsNothing);
  });
  */
}
