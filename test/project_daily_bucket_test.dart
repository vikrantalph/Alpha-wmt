import 'package:alpha_wmt/data/firestore/task_manager_directory.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('moving a task forward marks the earlier team done', () {
    expect(
      projectDailyBucket(
        delivered: false,
        current: false,
        assigned: true,
        stage: TaskManagerStage.internalTesting,
        historyStages: const [TaskManagerStage.tech],
      ),
      ProjectDailyBucket.done,
    );
  });

  test('moving a task back marks the sender pending', () {
    expect(
      projectDailyBucket(
        delivered: false,
        current: false,
        assigned: true,
        stage: TaskManagerStage.designing,
        historyStages: const [TaskManagerStage.tech],
      ),
      ProjectDailyBucket.pending,
    );
  });

  test('the team that receives a returned task sees it as ongoing', () {
    expect(
      projectDailyBucket(
        delivered: false,
        current: true,
        assigned: true,
        stage: TaskManagerStage.designing,
        historyStages: const [TaskManagerStage.designing],
      ),
      ProjectDailyBucket.ongoing,
    );
  });

  test('a task that has only moved forward stays ongoing', () {
    expect(
      projectDailyBucket(
        delivered: false,
        current: true,
        assigned: true,
        stage: TaskManagerStage.tech,
        historyStages: const [TaskManagerStage.designing],
      ),
      ProjectDailyBucket.ongoing,
    );
  });

  test('a task delivered today stays on the done list', () {
    final item = TaskManagerItem(
      id: '1',
      projectTaskId: 't1',
      projectTask: 'WMT',
      project: 'The Alpha Agency',
      title: 'Notification Setup for Mac',
      description: '',
      stage: TaskManagerStage.delivery,
    );
    expect(
      taskDeliveredToday(
        item: item,
        history: [
          TaskManagerHistory(
            id: 'h1',
            projectTaskId: 't1',
            projectTask: 'WMT',
            project: 'The Alpha Agency',
            action: 'moved',
            taskTitle: 'Notification Setup for Mac',
            actorId: 'ACS13',
            actorName: 'Shikhar',
            toStage: TaskManagerStage.delivery,
            createdAt: DateTime(2026, 12, 29, 10),
          ),
        ],
        today: DateTime(2026, 12, 29),
        datesIncludeToday: false,
      ),
      isTrue,
    );
  });

  test('a task delivered on an earlier day stays off the done list', () {
    final item = TaskManagerItem(
      id: '1',
      projectTaskId: 't1',
      projectTask: 'WMT',
      project: 'The Alpha Agency',
      title: 'Notification Setup for Mac',
      description: '',
      stage: TaskManagerStage.delivery,
    );
    expect(
      taskDeliveredToday(
        item: item,
        history: [
          TaskManagerHistory(
            id: 'h1',
            projectTaskId: 't1',
            projectTask: 'WMT',
            project: 'The Alpha Agency',
            action: 'moved',
            taskTitle: 'Notification Setup for Mac',
            actorId: 'ACS13',
            actorName: 'Shikhar',
            toStage: TaskManagerStage.delivery,
            createdAt: DateTime(2026, 12, 28, 19),
          ),
        ],
        today: DateTime(2026, 12, 29),
        datesIncludeToday: false,
      ),
      isFalse,
    );
  });
}
