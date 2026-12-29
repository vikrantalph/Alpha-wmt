import 'package:alpha_wmt/data/ai/alpha_ai_profile.dart';
import 'package:alpha_wmt/domain/models/workforce.dart';
import 'package:flutter_test/flutter_test.dart';

WorkTask _task(int i) => WorkTask(
  id: '$i',
  title: 'Task $i',
  detail: 'private detail',
  lane: '',
  assignee: '',
  timeLabel: '',
  priority: TaskPriority.high,
  today: true,
  done: false,
  project: 'Launch',
);

void main() {
  final now = DateTime(2026, 12, 29);

  test('describes the person and a few open tasks', () {
    final text = alphaAiProfile(
      name: 'Vikrant Jain',
      now: now,
      department: 'Design',
      leads: ['Design'],
      openTasks: [for (var i = 0; i < 8; i++) _task(i)],
    );
    expect(text, contains('Name: Vikrant Jain'));
    expect(text, contains('Department: Design'));
    expect(text, contains('Role: Team lead of Design'));
    expect(text, contains('Today: Tuesday, 2026-12-29'));
    expect(text, contains('Open tasks (8):'));
    expect(text, contains('- Task 4 (Open, high priority, project Launch)'));
    expect(text, isNot(contains('Task 5')));
    expect(text, isNot(contains('private detail')));
  });

  test('skips details that are missing', () {
    final text = alphaAiProfile(name: 'Asha', now: now, admin: true);
    expect(text, contains('Role: Admin'));
    expect(text, isNot(contains('Department')));
    expect(text, isNot(contains('Open tasks')));
  });
}
