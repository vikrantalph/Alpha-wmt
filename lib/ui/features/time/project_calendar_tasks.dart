import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/firestore/office_directory.dart';
import '../../../data/firestore/project_directory.dart';
import '../../../data/firestore/project_task_directory.dart';
import '../../../data/firestore/task_manager_directory.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../admin/project_access.dart';
import '../admin/project_task_manager.dart';

class _CalendarProjectTask {
  const _CalendarProjectTask({
    required this.project,
    required this.task,
    required this.people,
  });

  final ProjectRecord project;
  final ProjectTask task;
  final List<ProjectTeamMember> people;
}

/// Project tasks shown on the calendar for every day from their start date
/// through their end date.
class ProjectCalendarTasks extends StatefulWidget {
  const ProjectCalendarTasks({
    super.key,
    required this.date,
    this.groupByPerson = false,
    this.teamOnly = false,
    this.teamDepartments = const [],
    this.onDaysChanged,
  });

  final DateTime date;

  /// Admin and team views list each task under the people tagged on it.
  final bool groupByPerson;

  /// Limit grouped tasks to people in [teamDepartments].
  final bool teamOnly;
  final List<String> teamDepartments;

  final ValueChanged<Set<DateTime>>? onDaysChanged;

  @override
  State<ProjectCalendarTasks> createState() => _ProjectCalendarTasksState();
}

class _ProjectCalendarTasksState extends State<ProjectCalendarTasks> {
  List<_CalendarProjectTask> _tasks = const [];
  List<OfficePerson> _people = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  String _key(String id) => id.trim().toUpperCase();

  bool _covers(ProjectTask task, DateTime day) {
    final value = dateOnly(day);
    return !value.isBefore(dateOnly(task.startDate)) &&
        !value.isAfter(dateOnly(task.endDate));
  }

  Future<void> _load() async {
    if (!mounted) return;
    final session = SessionScope.of(context);
    final access = ProjectAccess(session);
    try {
      final results = await Future.wait([
        ProjectDirectory.loadProjects(),
        ProjectTaskDirectory.loadAll(),
        TaskManagerDirectory.loadAll(),
        FirebaseFirestore.instance.collection('appconst').doc('project').get(),
        OfficeDirectory.people(),
      ]);
      final projects = results[0] as List<ProjectRecord>;
      final projectTasks = results[1] as List<ProjectTask>;
      final boardItems = results[2] as List<TaskManagerItem>;
      final snapshot = results[3] as DocumentSnapshot<Map<String, dynamic>>;
      final people =
          results[4] as List<OfficePerson>? ?? const <OfficePerson>[];
      final rawTags = snapshot.data()?['task_manager_column_tags'];
      final columnTags = [
        if (rawTags is List)
          for (final entry in rawTags) ?TaskManagerColumnTags.fromMap(entry),
      ];

      final departments = {
        for (final person in people) _key(person.employeeId): person.department,
      };
      final loaded = <_CalendarProjectTask>[];
      for (final task in projectTasks) {
        ProjectRecord? project;
        for (final candidate in projects) {
          if (task.belongsTo(candidate)) {
            project = candidate;
            break;
          }
        }
        if (project == null || !access.canSeeTask(project, task)) continue;

        final tagged = <String, ProjectTeamMember>{};
        void add(ProjectTeamMember person) {
          final id = _key(person.id);
          if (id.isEmpty) return;
          tagged.putIfAbsent(id, () => person);
        }

        for (final person in task.members) {
          add(person);
        }
        if (task.members.isEmpty && task.teams.isNotEmpty) {
          final teams = {
            for (final team in task.teams) team.trim().toLowerCase(),
          };
          for (final person in people) {
            if (teams.contains(person.department.trim().toLowerCase())) {
              add(ProjectTeamMember(id: person.employeeId, name: person.name));
            }
          }
        }
        for (final tags in columnTags) {
          if (!tags.belongsTo(task)) continue;
          for (final person in tags.people) {
            add(person);
          }
        }
        for (final item in boardItems) {
          if (!item.belongsTo(task)) continue;
          for (final person in item.tagged) {
            add(person);
          }
          for (final assigned in item.assignmentHistory.values) {
            for (final person in assigned) {
              add(person);
            }
          }
        }
        final handler = project.handledById.trim();
        if (handler.isNotEmpty) {
          add(
            ProjectTeamMember(
              id: handler,
              name: project.handledByName.trim().isEmpty
                  ? handler
                  : project.handledByName.trim(),
            ),
          );
        }

        final everyone = widget.groupByPerson && !widget.teamOnly;
        final mine =
            access.isAdmin ||
            tagged.containsKey(access.employeeId) ||
            task.tags(
              employeeId: access.employeeId,
              department: departments[access.employeeId] ?? access.department,
            );
        if (!everyone && !widget.teamOnly && !mine) continue;

        loaded.add(
          _CalendarProjectTask(
            project: project,
            task: task,
            people: tagged.values.toList(),
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _tasks = loaded;
        _people = people;
        _loaded = true;
      });
      final days = <DateTime>{};
      for (final entry in loaded) {
        if (!_visible(entry)) continue;
        var day = dateOnly(entry.task.startDate);
        final end = dateOnly(entry.task.endDate);
        while (!day.isAfter(end)) {
          days.add(day);
          day = DateTime(day.year, day.month, day.day + 1);
        }
      }
      widget.onDaysChanged?.call(days);
    } on Object {
      if (!mounted) return;
      setState(() => _loaded = true);
    }
  }

  Set<String> get _teamIds {
    final names = {
      for (final name in widget.teamDepartments) name.trim().toLowerCase(),
    };
    return {
      for (final person in _people)
        if (names.contains(person.department.trim().toLowerCase()))
          _key(person.employeeId),
    };
  }

  bool _visible(_CalendarProjectTask entry) {
    if (!widget.teamOnly) return true;
    final team = _teamIds;
    return entry.people.any((person) => team.contains(_key(person.id)));
  }

  String _personName(ProjectTeamMember person) {
    final name = person.name.trim();
    return name.isEmpty ? person.id.trim() : name;
  }

  String _capitalized(String value) {
    final text = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return text;
    return text[0].toUpperCase() + text.substring(1);
  }

  String _day(DateTime value) =>
      '${value.day} ${monthShort(value)} ${value.year}';

  Future<void> _open(_CalendarProjectTask entry) async {
    final access = ProjectAccess(SessionScope.of(context));
    await openProjectTaskManager(
      context,
      project: entry.project,
      task: entry.task,
      canManage: access.canEdit(entry.project) && !widget.teamOnly,
      readOnly: widget.teamOnly,
    );
    if (mounted) await _load();
  }

  Widget _card(_CalendarProjectTask entry) {
    final task = entry.task;
    final days =
        dateOnly(task.endDate).difference(dateOnly(task.startDate)).inDays + 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: const Color(0xFF151515),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _open(entry),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AlphaColors.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        entry.project.name.toUpperCase(),
                        style: AlphaType.mark(
                          10,
                          color: AlphaColors.mist,
                          tracking: 1.4,
                        ),
                      ),
                    ),
                    Text(
                      task.statusLabel,
                      style: AlphaType.body(
                        11,
                        weight: FontWeight.w700,
                        color: task.active
                            ? AlphaColors.white
                            : AlphaColors.mute,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                AlphaDisplayText(
                  _capitalized(task.heading),
                  size: 22,
                ),
                const SizedBox(height: 8),
                Text(
                  '${_day(task.startDate)}  –  ${_day(task.endDate)}'
                  '${days > 0 ? '  ·  ${days == 1 ? '1 day' : '$days days'}' : ''}',
                  style: AlphaType.body(12, color: AlphaColors.mist),
                ),
                if (entry.people.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    entry.people
                        .map((person) => '@${_personName(person)}')
                        .join(', '),
                    style: AlphaType.body(12, color: AlphaColors.mute),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: CircularProgressIndicator(color: AlphaColors.white),
        ),
      );
    }
    final onDay = [
      for (final entry in _tasks)
        if (_covers(entry.task, widget.date) && _visible(entry)) entry,
    ];
    if (onDay.isEmpty) {
      return Text(
        'No project task.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    if (!widget.groupByPerson) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'PROJECT TASKS',
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.4),
          ),
          const SizedBox(height: 12),
          for (final entry in onDay) _card(entry),
        ],
      );
    }

    final team = _teamIds;
    final groups = <String, List<_CalendarProjectTask>>{};
    final names = <String, String>{};
    for (final entry in onDay) {
      final people = [
        for (final person in entry.people)
          if (!widget.teamOnly || team.contains(_key(person.id))) person,
      ];
      if (people.isEmpty) {
        groups.putIfAbsent('Unassigned', () => []).add(entry);
        names['Unassigned'] = 'Unassigned';
        continue;
      }
      for (final person in people) {
        final id = _key(person.id);
        names[id] = _personName(person);
        groups.putIfAbsent(id, () => []).add(entry);
      }
    }
    final keys = groups.keys.toList()
      ..sort((a, b) {
        if (a == 'Unassigned') return 1;
        if (b == 'Unassigned') return -1;
        return names[a]!.toLowerCase().compareTo(names[b]!.toLowerCase());
      });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final key in keys) ...[
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 10),
            child: Row(
              children: [
                const Icon(
                  Icons.person_outline,
                  size: 18,
                  color: AlphaColors.white,
                ),
                const SizedBox(width: 8),
                Text(
                  _capitalized(names[key] ?? key),
                  style: AlphaType.body(18, weight: FontWeight.w700),
                ),
                const SizedBox(width: 8),
                Text(
                  '${groups[key]!.length}',
                  style: AlphaType.figures(12, color: AlphaColors.mist),
                ),
              ],
            ),
          ),
          for (final entry in groups[key]!) _card(entry),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}
