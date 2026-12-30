import 'package:alpha_wmt/data/firestore/task_manager_directory.dart';
import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:alpha_wmt/ui/core/session_scope.dart';
import 'package:alpha_wmt/ui/features/admin/admin_tasks_view.dart';
import 'package:alpha_wmt/ui/features/admin/task_manager_board.dart';
import 'package:alpha_wmt/ui/features/tasks/project_daily_tasks.dart';
import 'package:alpha_wmt/ui/features/tasks/tasks_view.dart';
import 'package:alpha_wmt/ui/session/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('team lead Team includes the lead and the rest of the team', () {
    expect(
      projectDailyInScope(
        canSeeTeam: true,
        showTeam: true,
        csTeam: false,
        personId: 'TL1',
        selfId: 'TL1',
        handledById: '',
      ),
      isTrue,
    );
    expect(
      projectDailyInScope(
        canSeeTeam: true,
        showTeam: true,
        csTeam: false,
        personId: 'EMP2',
        selfId: 'TL1',
        handledById: '',
      ),
      isTrue,
    );
    expect(
      projectDailyInScope(
        canSeeTeam: true,
        showTeam: false,
        csTeam: false,
        personId: 'TL1',
        selfId: 'TL1',
        handledById: '',
      ),
      isTrue,
    );
    expect(
      projectDailyInScope(
        canSeeTeam: true,
        showTeam: false,
        csTeam: false,
        personId: 'EMP2',
        selfId: 'TL1',
        handledById: '',
      ),
      isFalse,
    );
  });

  test('a new task starts from and to on today', () {
    final rangeStart = DateTime(2026, 12, 28);
    final rangeEnd = DateTime(2027, 1, 7);
    expect(
      taskFormDefaultDay(
        today: DateTime(2026, 12, 30),
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
      ),
      DateTime(2026, 12, 30),
    );
    expect(
      taskFormDefaultDay(
        today: DateTime(2026, 12, 1),
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
      ),
      rangeStart,
    );
    expect(
      taskFormDefaultDay(
        today: DateTime(2027, 2, 1),
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
      ),
      rangeEnd,
    );
  });

  test('a task day includes the start, the end, and days between', () {
    final start = DateTime(2026, 12, 29);
    final end = DateTime(2026, 12, 31);
    expect(projectDailyIncludesDay(start, end, DateTime(2026, 12, 29)), isTrue);
    expect(projectDailyIncludesDay(start, end, DateTime(2026, 12, 30)), isTrue);
    expect(projectDailyIncludesDay(start, end, DateTime(2026, 12, 31)), isTrue);
    expect(
      projectDailyIncludesDay(start, end, DateTime(2026, 12, 28)),
      isFalse,
    );
    expect(projectDailyIncludesDay(start, end, DateTime(2027, 1, 1)), isFalse);
  });

  test('a task dated 2 Jan to 5 Jan stays off 30 Dec', () {
    expect(
      projectDailyBoardItemOnDay(
        day: DateTime(2026, 12, 30),
        projectStart: DateTime(2026, 12, 1),
        projectEnd: DateTime(2027, 1, 31),
        startDate: DateTime(2027, 1, 2),
        endDate: DateTime(2027, 1, 5),
      ),
      isFalse,
    );
    expect(
      projectDailyBoardItemOnDay(
        day: DateTime(2027, 1, 2),
        projectStart: DateTime(2026, 12, 1),
        projectEnd: DateTime(2027, 1, 31),
        startDate: DateTime(2027, 1, 2),
        endDate: DateTime(2027, 1, 5),
      ),
      isTrue,
    );
    expect(
      projectDailyBoardItemOnDay(
        day: DateTime(2027, 1, 5),
        projectStart: DateTime(2026, 12, 1),
        projectEnd: DateTime(2027, 1, 31),
        startDate: DateTime(2027, 1, 2),
        endDate: DateTime(2027, 1, 5),
      ),
      isTrue,
    );
    expect(
      projectDailyBoardItemOnDay(
        day: DateTime(2027, 1, 6),
        projectStart: DateTime(2026, 12, 1),
        projectEnd: DateTime(2027, 1, 31),
        startDate: DateTime(2027, 1, 2),
        endDate: DateTime(2027, 1, 5),
      ),
      isFalse,
    );
  });

  test('saved board dates stay on 2 Jan to 5 Jan', () {
    final stamped = TaskManagerItem.fromMap({
      'title': 'Future task',
      'start_date': '2027-01-02',
      'end_date': '2027-01-05',
    });
    expect(stamped, isNotNull);
    expect(
      projectDailyBoardItemOnDay(
        day: DateTime(2026, 12, 30),
        projectStart: DateTime(2026, 12, 1),
        projectEnd: DateTime(2027, 1, 31),
        startDate: stamped!.startDate,
        endDate: stamped.endDate,
      ),
      isFalse,
    );

    final timed = TaskManagerItem.fromMap({
      'title': 'Future task',
      'start_date': Timestamp.fromDate(DateTime(2027, 1, 2)),
      'end_date': Timestamp.fromDate(DateTime(2027, 1, 5)),
    });
    expect(timed, isNotNull);
    expect(
      projectDailyBoardItemOnDay(
        day: DateTime(2026, 12, 30),
        projectStart: DateTime(2026, 12, 1),
        projectEnd: DateTime(2027, 1, 31),
        startDate: timed!.startDate,
        endDate: timed.endDate,
      ),
      isFalse,
    );
    expect(
      projectDailyBoardItemOnDay(
        day: DateTime(2027, 1, 2),
        projectStart: DateTime(2026, 12, 1),
        projectEnd: DateTime(2027, 1, 31),
        startDate: timed.startDate,
        endDate: timed.endDate,
      ),
      isTrue,
    );
  });

  testWidgets('the day switcher moves to the next and previous day', (
    tester,
  ) async {
    var day = DateTime(2026, 12, 30);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAlphaTheme(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return TaskDaySwitcher(
                day: day,
                onChanged: (next) => setState(() => day = next),
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('30 DEC'), findsOneWidget);
    await tester.tap(find.byTooltip('Next day'));
    await tester.pump();
    expect(find.text('31 DEC'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous day'));
    await tester.pump();
    expect(find.text('30 DEC'), findsOneWidget);
  });

  testWidgets('admin tasks keeps the day switcher beside copy', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = SessionController();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      SessionScope(
        controller: session,
        child: MaterialApp(
          theme: buildAlphaTheme(),
          home: const Scaffold(body: AdminTasksView()),
        ),
      ),
    );
    await tester.pump();

    final today = DateTime.now();
    expect(find.byTooltip('Copy tasks'), findsOneWidget);
    expect(find.byTooltip('Previous day'), findsOneWidget);
    expect(find.byTooltip('Next day'), findsOneWidget);
    expect(find.text(taskDayLabel(today)), findsOneWidget);

    await tester.tap(find.byTooltip('Next day'));
    await tester.pump();
    final next = DateTime(today.year, today.month, today.day + 1);
    expect(find.text(taskDayLabel(next)), findsOneWidget);
  });

  testWidgets('personal tasks keeps the day switcher beside copy', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = SessionController();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      SessionScope(
        controller: session,
        child: MaterialApp(
          theme: buildAlphaTheme(),
          home: const Scaffold(body: TasksView()),
        ),
      ),
    );
    await tester.pump();

    expect(find.byTooltip('Copy tasks'), findsOneWidget);
    expect(find.byTooltip('Next day'), findsOneWidget);
    await tester.tap(find.byTooltip('Next day'));
    await tester.pump();
    final today = DateTime.now();
    final next = DateTime(today.year, today.month, today.day + 1);
    expect(find.text(taskDayLabel(next)), findsOneWidget);
  });
}
