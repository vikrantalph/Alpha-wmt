import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/office_directory.dart';
import '../../../data/firestore/project_directory.dart';
import '../../../data/firestore/project_task_directory.dart';
import '../../../data/firestore/task_manager_directory.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../admin/project_access.dart';
import '../admin/project_task_manager.dart';

class _ProjectDailyItem {
  const _ProjectDailyItem({
    required this.project,
    required this.projectTask,
    required this.title,
    required this.detail,
    required this.taskName,
    required this.bucket,
    this.boardItem,
    this.personId = '',
    this.personName = '',
    this.viewOnly = false,
  });

  final String personId;
  final String personName;
  final bool viewOnly;

  final ProjectRecord project;
  final ProjectTask projectTask;
  final String title;
  final String detail;
  final String taskName;
  final ProjectDailyBucket bucket;
  final TaskManagerItem? boardItem;

  bool get done => bucket == ProjectDailyBucket.done;
  bool get pending => bucket == ProjectDailyBucket.pending;
}

/// Project tasks and task board tasks assigned to the signed-in person for
/// today, shown on the daily Tasks page.
class ProjectDailyTasks extends StatefulWidget {
  const ProjectDailyTasks({super.key});

  @override
  State<ProjectDailyTasks> createState() => ProjectDailyTasksState();
}

class ProjectDailyTasksState extends State<ProjectDailyTasks> {
  List<_ProjectDailyItem> _items = const [];
  bool _loaded = false;
  bool _admin = false;
  bool _canSeeTeam = false;
  bool _csTeam = false;
  bool _leadTeam = false;
  ProjectDailyBucket? _bucket;
  bool _showTeam = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  bool _includesToday(DateTime start, DateTime end) {
    final today = dateOnly(DateTime.now());
    final from = dateOnly(start);
    final to = dateOnly(end);
    return !today.isBefore(from) && !today.isAfter(to);
  }

  bool _sameId(String left, String right) =>
      left.trim().toUpperCase() == right.trim().toUpperCase();

  Future<void> _load() async {
    if (!mounted) return;
    final session = SessionScope.of(context);
    final access = ProjectAccess(session);
    final me = access.employeeId;
    _admin = access.isAdmin;
    _csTeam = !_admin && AppConst.isClientServicing(session.department);
    _leadTeam = !_admin && session.isCare && !_csTeam;
    _canSeeTeam = _csTeam || _leadTeam;
    if (me.isEmpty) {
      setState(() => _loaded = true);
      return;
    }
    try {
      final results = await Future.wait([
        ProjectDirectory.loadProjects(),
        ProjectTaskDirectory.loadAll(),
        TaskManagerDirectory.loadAll(),
        TaskManagerDirectory.loadAllHistory(),
        if (_canSeeTeam) OfficeDirectory.people(),
      ]);
      final projects = results[0] as List<ProjectRecord>;
      final projectTasks = results[1] as List<ProjectTask>;
      final boardItems = results[2] as List<TaskManagerItem>;
      final history = results[3] as List<TaskManagerHistory>;
      final people = _canSeeTeam
          ? (results[4] as List<OfficePerson>? ?? const <OfficePerson>[])
          : const <OfficePerson>[];
      final departments = {
        for (final name in session.careDepartmentNames)
          name.trim().toLowerCase(),
      };
      final teamIds = {
        if (_leadTeam)
          for (final person in people)
            if (!_sameId(person.employeeId, me) &&
                departments.contains(person.department.trim().toLowerCase()))
              person.employeeId.trim().toUpperCase(),
      };
      final teamNames = {
        for (final person in people)
          person.employeeId.trim().toUpperCase(): person.name,
      };
      final items = <_ProjectDailyItem>[];

      bool assignedTo(List<ProjectTeamMember> tagged, String id) =>
          tagged.any((person) => _sameId(person.id, id));

      String nameOf(ProjectTeamMember person) {
        final name = person.name.trim();
        if (name.isNotEmpty) return name;
        return teamNames[person.id.trim().toUpperCase()] ?? person.id.trim();
      }

      ProjectRecord? projectOf(ProjectTask task) {
        for (final project in projects) {
          if (task.belongsTo(project)) return project;
        }
        return null;
      }

      for (final task in projectTasks) {
        final project = projectOf(task);
        if (project == null || !access.canSeeTask(project, task)) continue;
        final handled = _csTeam && access.handles(project);
        final taskToday = _includesToday(task.startDate, task.endDate);
        if (!handled && !taskToday) continue;

        final assigned = [
          for (final item in boardItems)
            if (item.belongsTo(task)) item,
        ];
        for (final item in assigned) {
          final start = item.startDate;
          final end = item.endDate;
          final itemToday =
              start == null || end == null || _includesToday(start, end);
          final delivered = item.columns.first == TaskManagerStage.delivery;
          final deliveredToday = taskDeliveredToday(
            item: item,
            history: history,
            today: DateTime.now(),
            datesIncludeToday: itemToday,
          );
          if (delivered && !deliveredToday) continue;
          if (!delivered && !handled && !itemToday) continue;
          final known = <String, ProjectTeamMember>{};
          for (final people in [
            item.tagged,
            ...item.assignmentHistory.values,
          ]) {
            for (final person in people) {
              final id = person.id.trim().toUpperCase();
              if (id.isEmpty) continue;
              known.putIfAbsent(id, () => person);
            }
          }

          final todayItem = delivered ? deliveredToday : taskToday && itemToday;
          final subjects = <String>[
            if (_admin && todayItem) ...known.keys,
            if (!_admin && todayItem) me,
            if (_leadTeam && todayItem)
              for (final id in known.keys)
                if (teamIds.contains(id)) id,
            if (handled) ...known.keys,
          ];
          if (((_admin && todayItem) || handled) && known.isEmpty) {
            subjects.add('');
          }

          for (final id in subjects.toSet()) {
            final current = id.isEmpty || assignedTo(item.tagged, id);
            final previous =
                id.isNotEmpty &&
                item.assignmentHistory.values.any(
                  (people) => assignedTo(people, id),
                );
            if (id.isNotEmpty && !current && !previous) continue;
            final person = known[id];
            items.add(
              _ProjectDailyItem(
                project: project,
                projectTask: task,
                title: item.title,
                taskName: task.heading,
                detail: [
                  project.name,
                  taskManagerStageLabel(item.columns.first),
                  if (item.priority.isNotEmpty) '${item.priority} priority',
                ].join(' · '),
                bucket: projectDailyBucket(
                  delivered: delivered,
                  current: current,
                  assigned: id.isNotEmpty,
                  stage: item.columns.first,
                  historyStages: [
                    for (final entry in item.assignmentHistory.entries)
                      if (id.isEmpty || assignedTo(entry.value, id)) entry.key,
                  ],
                ),
                boardItem: item,
                personId: id,
                personName: id.isEmpty
                    ? 'Unassigned'
                    : person == null
                    ? (teamNames[id] ?? id)
                    : nameOf(person),
                viewOnly: (_leadTeam || _csTeam) && id != me,
              ),
            );
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _items = items;
        _loaded = true;
      });
    } on Object {
      if (!mounted) return;
      setState(() => _loaded = true);
    }
  }

  List<_ProjectDailyItem> get _visible => [
    for (final item in _items)
      if ((_bucket == null || item.bucket == _bucket) && _inScope(item)) item,
  ];

  String get _filterLabel {
    final scope = !_canSeeTeam
        ? (_admin ? 'Studio' : '')
        : _showTeam
        ? (_csTeam ? 'Project' : 'Team')
        : 'Personal';
    final bucket = _bucket == null ? 'All' : _bucketName(_bucket!);
    return [if (scope.isNotEmpty) scope, bucket].join(' · ');
  }

  String _copyText() {
    final now = DateTime.now();
    final lines = <String>[
      'Tasks for ${now.day} ${monthShort(now)} ${now.year}',
      'Filter: $_filterLabel',
      '',
    ];
    final visible = _visible;
    if (visible.isEmpty) {
      lines.add('No tasks in this filter.');
      return lines.join('\n');
    }

    String compact(String value) =>
        value.replaceAll(RegExp(r'\s+'), ' ').trim();

    String priorityMark(String priority) => switch (priority.trim().toLowerCase()) {
      'high' => ' (1)',
      'medium' => ' (2)',
      'low' => ' (3)',
      _ => '',
    };

    void addItems(List<_ProjectDailyItem> items, {String indent = ''}) {
      final buckets = _bucket == null
          ? ProjectDailyBucket.values
          : <ProjectDailyBucket>[_bucket!];
      for (final bucket in buckets) {
        for (final item in items) {
          if (item.bucket != bucket) continue;
          final heading = compact(item.taskName);
          final title = compact(item.title);
          final status = _bucketName(item.bucket).toLowerCase();
          final priority = item.boardItem?.priority ?? '';
          lines.add(
            '$indent$heading - $title - $status${priorityMark(priority)}',
          );
        }
      }
    }

    if (_admin || ((_csTeam || _leadTeam) && _showTeam)) {
      for (final person in _peopleGroups(visible)) {
        lines.add(person.name);
        addItems(person.items, indent: '  ');
        lines.add('');
      }
    } else {
      addItems(visible);
    }
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    return lines.join('\n');
  }

  /// Copies the tasks that match the filters currently on screen.
  Future<void> copyVisible() async {
    if (!_loaded) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AlphaColors.ink,
          content: Text('Tasks are still loading.', style: AlphaType.body(14)),
        ),
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: _copyText()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text('Copied.', style: AlphaType.body(14)),
      ),
    );
  }

  Future<void> _open(_ProjectDailyItem item) async {
    final access = ProjectAccess(SessionScope.of(context));
    await openProjectTaskManager(
      context,
      project: item.project,
      task: item.projectTask,
      canManage: access.canEdit(item.project) && !item.viewOnly,
      readOnly: item.viewOnly,
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: CircularProgressIndicator(color: AlphaColors.white),
        ),
      );
    }
    final visible = _visible;
    if (_items.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [_filters(), const SizedBox(height: 12), _empty()],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _filters(),
          const SizedBox(height: 14),
          Row(
            children: [
              Text(
                _admin || (_canSeeTeam && _showTeam)
                    ? (_csTeam
                          ? 'PROJECTS YOU HANDLE'
                          : _canSeeTeam
                          ? 'TEAM PROJECT TASKS FOR TODAY'
                          : 'ALL PROJECT TASKS FOR TODAY')
                    : 'PROJECT TASKS FOR TODAY',
                style: AlphaType.mark(
                  11,
                  color: AlphaColors.mist,
                  tracking: 1.6,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: AlphaColors.ink,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${visible.length}',
                  style: AlphaType.figures(11, color: AlphaColors.mist),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (visible.isEmpty)
            _empty()
          else if (_admin || ((_csTeam || _leadTeam) && _showTeam))
            for (final person in _peopleGroups(visible)) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.person_outline,
                      size: 18,
                      color: AlphaColors.white,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _capitalized(person.name),
                      style: AlphaType.body(18, weight: FontWeight.w700),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AlphaColors.ink,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${person.items.length}',
                        style: AlphaType.figures(11, color: AlphaColors.mist),
                      ),
                    ),
                  ],
                ),
              ),
              _taskGrid(person.items),
              const SizedBox(height: 18),
            ]
          else
            _taskGrid(visible),
        ],
      ),
    );
  }

  String get _selfId => ProjectAccess(SessionScope.of(context)).employeeId;

  bool _inScope(_ProjectDailyItem item) {
    if (!_canSeeTeam) return true;
    if (!_showTeam) return item.personId == _selfId;
    if (_csTeam) return _sameId(item.project.handledById, _selfId);
    return item.personId != _selfId;
  }

  Widget _filters() {
    final scoped = [
      for (final item in _items)
        if (_inScope(item)) item,
    ];
    final ongoingCount = scoped
        .where((item) => item.bucket == ProjectDailyBucket.ongoing)
        .length;
    final pendingCount = scoped
        .where((item) => item.bucket == ProjectDailyBucket.pending)
        .length;
    final doneCount = scoped
        .where((item) => item.bucket == ProjectDailyBucket.done)
        .length;

    Widget chip(String label, bool selected, VoidCallback onTap) {
      return Material(
        color: selected ? AlphaColors.white : const Color(0xFF151515),
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected ? AlphaColors.white : AlphaColors.line,
              ),
            ),
            child: Text(
              label,
              style: AlphaType.body(
                13,
                weight: FontWeight.w700,
                color: selected ? AlphaColors.black : AlphaColors.mist,
              ),
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (_canSeeTeam) ...[
          chip('Personal', !_showTeam, () => setState(() => _showTeam = false)),
          chip(
            _csTeam ? 'Project' : 'Team',
            _showTeam,
            () => setState(() => _showTeam = true),
          ),
          Container(width: 1, height: 24, color: AlphaColors.line),
        ],
        chip(
          'All (${scoped.length})',
          _bucket == null,
          () => setState(() => _bucket = null),
        ),
        chip(
          'Ongoing ($ongoingCount)',
          _bucket == ProjectDailyBucket.ongoing,
          () => setState(() => _bucket = ProjectDailyBucket.ongoing),
        ),
        chip(
          'Pending ($pendingCount)',
          _bucket == ProjectDailyBucket.pending,
          () => setState(() => _bucket = ProjectDailyBucket.pending),
        ),
        chip(
          'Done ($doneCount)',
          _bucket == ProjectDailyBucket.done,
          () => setState(() => _bucket = ProjectDailyBucket.done),
        ),
      ],
    );
  }

  Widget _empty() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      decoration: BoxDecoration(
        color: const Color(0xFF111111),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        children: [
          const Icon(Icons.folder_outlined, size: 28, color: AlphaColors.mute),
          const SizedBox(height: 12),
          Text(
            _csTeam && _showTeam
                ? 'No tasks on projects you handle.'
                : switch (_bucket) {
                    null => 'No project tasks for today.',
                    ProjectDailyBucket.done =>
                      'No done project tasks for today.',
                    ProjectDailyBucket.pending =>
                      'No pending project tasks for today.',
                    ProjectDailyBucket.ongoing =>
                      'No ongoing project tasks for today.',
                  },
            style: AlphaType.body(16, weight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            _csTeam && _showTeam
                ? 'Work on projects you handle appears here, with who is doing each task.'
                : switch (_bucket) {
                    null => 'Project tasks assigned for today appear here.',
                    ProjectDailyBucket.done =>
                      'Tasks moved on to the next department appear here.',
                    ProjectDailyBucket.pending =>
                      'Tasks moved back to an earlier department appear here.',
                    ProjectDailyBucket.ongoing =>
                      'Project tasks assigned for today appear here.',
                  },
            textAlign: TextAlign.center,
            style: AlphaType.body(13, color: AlphaColors.mute),
          ),
        ],
      ),
    );
  }

  /// Admin tasks grouped by the person each task is assigned to.
  List<({String name, List<_ProjectDailyItem> items})> _peopleGroups(
    List<_ProjectDailyItem> items,
  ) {
    final groups = <String, List<_ProjectDailyItem>>{};
    final names = <String, String>{};
    for (final item in items) {
      final key = item.personId.isEmpty ? 'Unassigned' : item.personId;
      names[key] = item.personId.isEmpty
          ? 'Unassigned'
          : item.personName.isEmpty
          ? item.personId
          : item.personName;
      groups.putIfAbsent(key, () => []).add(item);
    }
    final keys = groups.keys.toList()
      ..sort((a, b) {
        if (a == 'Unassigned') return 1;
        if (b == 'Unassigned') return -1;
        return (names[a] ?? a).toLowerCase().compareTo(
          (names[b] ?? b).toLowerCase(),
        );
      });
    return [
      for (final key in keys)
        (
          name: key == 'Unassigned' ? 'Unassigned' : (names[key] ?? key),
          items: groups[key]!,
        ),
    ];
  }

  String _bucketName(ProjectDailyBucket bucket) => switch (bucket) {
    ProjectDailyBucket.ongoing => 'Ongoing',
    ProjectDailyBucket.pending => 'Pending',
    ProjectDailyBucket.done => 'Done',
  };

  Widget _taskGrid(List<_ProjectDailyItem> items) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final groups = <String, List<_ProjectDailyItem>>{};
        for (final item in items) {
          final task = item.projectTask;
          final key = task.id.isNotEmpty
              ? task.id
              : '${item.project.id}|${task.heading}';
          groups.putIfAbsent(key, () => []).add(item);
        }
        final columns = constraints.maxWidth >= 1100
            ? 3
            : constraints.maxWidth >= 680
            ? 2
            : 1;
        const gap = 12.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final group in groups.values)
              SizedBox(width: width, child: _group(group)),
          ],
        );
      },
    );
  }

  String _capitalized(String value) {
    final text = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return text;
    return text[0].toUpperCase() + text.substring(1);
  }

  String _day(DateTime value) =>
      '${value.day} ${monthShort(value)} ${value.year}';

  Widget _group(List<_ProjectDailyItem> group) {
    final first = group.first;
    final task = first.projectTask;
    final days =
        dateOnly(task.endDate).difference(dateOnly(task.startDate)).inDays + 1;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF151515),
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
                  first.project.name.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AlphaType.mark(
                    10,
                    color: AlphaColors.mist,
                    tracking: 1.4,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: task.active
                        ? AlphaColors.white.withValues(alpha: 0.35)
                        : AlphaColors.line,
                  ),
                ),
                child: Text(
                  task.statusLabel,
                  style: AlphaType.body(
                    11,
                    weight: FontWeight.w700,
                    color: task.active ? AlphaColors.white : AlphaColors.mute,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: () => _open(first),
            child: Text(
              _capitalized(task.heading),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AlphaType.display(24),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: AlphaColors.black.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AlphaColors.line),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.calendar_today_outlined,
                  size: 14,
                  color: AlphaColors.mute,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${_day(task.startDate)}  –  ${_day(task.endDate)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AlphaType.body(12, color: AlphaColors.mist),
                  ),
                ),
                if (days > 0)
                  Text(
                    days == 1 ? '1 day' : '$days days',
                    style: AlphaType.body(12, color: AlphaColors.mute),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '${_admin || (_csTeam && _showTeam) ? 'TASKS' : 'YOUR TASKS'}  ${group.length}',
            style: AlphaType.mark(10, color: AlphaColors.mute, tracking: 1.4),
          ),
          const SizedBox(height: 8),
          for (var index = 0; index < group.length; index++) ...[
            if (index > 0) const SizedBox(height: 8),
            _card(group[index]),
          ],
        ],
      ),
    );
  }

  Widget _card(_ProjectDailyItem item) {
    return Material(
      color: const Color(0xFF151515),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(item),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AlphaColors.line),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: item.done ? AlphaColors.white : AlphaColors.ink,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AlphaColors.line),
                ),
                child: Icon(
                  item.boardItem == null
                      ? Icons.folder_outlined
                      : item.done
                      ? Icons.check
                      : item.pending
                      ? Icons.replay
                      : Icons.task_alt,
                  size: 18,
                  color: item.done ? AlphaColors.black : AlphaColors.white,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _capitalized(item.title),
                      style: AlphaType.body(
                        14,
                        weight: FontWeight.w700,
                        color: item.done ? AlphaColors.mute : AlphaColors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        _bucketName(item.bucket),
                        if (item.boardItem != null)
                          taskManagerStageLabel(item.boardItem!.columns.first),
                        if (item.boardItem != null &&
                            item.boardItem!.priority.isNotEmpty)
                          '${item.boardItem!.priority} priority',
                        if ((_admin || (_csTeam && _showTeam)) &&
                            item.boardItem != null)
                          item.boardItem!.tagged.isEmpty
                              ? 'Unassigned'
                              : item.boardItem!.tagged
                                    .map(
                                      (person) =>
                                          '@${person.name.trim().isEmpty ? person.id : person.name.trim()}',
                                    )
                                    .join(', '),
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(12, color: AlphaColors.mute),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: item.done ? AlphaColors.white : AlphaColors.ink,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AlphaColors.line),
                ),
                child: Text(
                  _bucketName(item.bucket),
                  style: AlphaType.body(
                    11,
                    weight: FontWeight.w700,
                    color: item.done ? AlphaColors.black : AlphaColors.white,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.chevron_right,
                size: 18,
                color: AlphaColors.mute,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
