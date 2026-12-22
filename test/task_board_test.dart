import 'package:alpha_wmt/domain/models/workforce.dart';
import 'package:alpha_wmt/ui/features/tasks/task_board.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('dragging a card into Testing changes its status', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    TaskStatus? moved;
    final task = WorkTask(
      id: 't1',
      title: 'Design review',
      detail: '',
      lane: '',
      assignee: 'Asha',
      timeLabel: '',
      priority: TaskPriority.normal,
      today: true,
      done: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskBoard(
            items: [TaskBoardItem(key: task.id, task: task, onTap: () {})],
            onMove: (item, status) => moved = status,
          ),
        ),
      ),
    );

    expect(find.text('OPEN'), findsOneWidget);
    expect(find.text('IN PROGRESS'), findsOneWidget);
    expect(find.text('TESTING'), findsOneWidget);
    expect(find.text('PRODUCT'), findsOneWidget);
    expect(find.text('DONE'), findsOneWidget);

    final card = tester.getCenter(find.text('Design review'));
    final testing = tester.getCenter(find.text('TESTING'));
    final gesture = await tester.startGesture(card);
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(testing);
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(moved, TaskStatus.testing);
    debugDefaultTargetPlatformOverride = null;
  });

  test('older tasks keep their open or done state', () {
    expect(taskStatusOf(null, done: false), TaskStatus.open);
    expect(taskStatusOf(null, done: true), TaskStatus.done);
    expect(taskStatusOf('inProgress', done: false), TaskStatus.inProgress);
    expect(taskStatusOf('testing', done: false), TaskStatus.testing);
    expect(taskStatusOf('product', done: false), TaskStatus.product);

    final task = WorkTask(
      id: 't2',
      title: 'Build',
      detail: '',
      lane: '',
      assignee: 'Asha',
      timeLabel: '',
      priority: TaskPriority.normal,
      today: true,
      done: false,
      status: TaskStatus.testing,
    );
    expect(task.copyWith(title: 'Build again').boardStatus, TaskStatus.testing);
    expect(task.copyWith(status: TaskStatus.done).done, isTrue);
    expect(
      task.copyWith(status: TaskStatus.done).copyWith(done: false).boardStatus,
      TaskStatus.open,
    );
  });
}
