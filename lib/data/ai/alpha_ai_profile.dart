import '../../domain/models/workforce.dart';

const _maxTasks = 5;

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String _clip(String value) {
  final line = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  return line.length > 80 ? '${line.substring(0, 80)}…' : line;
}

/// A short note about the person asking, so Alpha AI can fit its answers to
/// them. Contact details and credentials are left out.
String alphaAiProfile({
  required String name,
  required DateTime now,
  String department = '',
  bool admin = false,
  List<String> leads = const [],
  List<WorkTask> openTasks = const [],
}) {
  final role = admin
      ? 'Admin'
      : leads.isNotEmpty
      ? 'Team lead of ${leads.map(_clip).join(', ')}'
      : 'Team member';
  final day = now.toIso8601String().substring(0, 10);
  final lines = [
    'About the person asking:',
    if (name.trim().isNotEmpty) 'Name: ${_clip(name)}',
    'Company: The Alpha Agency',
    if (department.trim().isNotEmpty) 'Department: ${_clip(department)}',
    'Role: $role',
    'Today: ${_weekdays[now.weekday - 1]}, $day',
  ];
  if (openTasks.isNotEmpty) {
    lines.add('Open tasks (${openTasks.length}):');
    for (final task in openTasks.take(_maxTasks)) {
      final project = _clip(task.project ?? '');
      final notes = [
        taskStatusLabel(task.boardStatus),
        if (task.priority == TaskPriority.high) 'high priority',
        if (project.isNotEmpty) 'project $project',
      ];
      lines.add('- ${_clip(task.title)} (${notes.join(', ')})');
    }
  }
  lines.add(
    'Use these details only when they help the answer. '
    'Do not list them back unless asked.',
  );
  return lines.join('\n');
}
