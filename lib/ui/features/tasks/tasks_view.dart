import 'package:cupertino_ui/cupertino_ui.dart' as cupertino;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/office_directory.dart';
import '../../../data/firestore/task_directory.dart';
import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../core/widgets/sheets.dart';
import '../../session/session_controller.dart';
import 'project_daily_tasks.dart';
import 'task_board.dart';

/// Shows one task. Your own task opens with its actions; anyone else's is read only.
/// Returns false when the task is gone.
Future<bool> openTaskById(
  BuildContext context, {
  required String taskId,
  required String ownerId,
  required String ownerName,
}) async {
  final session = SessionScope.of(context);
  final self = session.account?.employeeId.trim().toUpperCase() ?? '';
  final owner = ownerId.trim().toUpperCase();
  if (taskId.isEmpty || owner.isEmpty) return false;
  if (owner == self) {
    WorkTask? find() {
      for (final task in session.myTasks) {
        if (task.id == taskId) return task;
      }
      return null;
    }

    var task = find();
    if (task == null) {
      await session.reloadTasks();
      task = find();
    }
    if (task == null || !context.mounted) return false;
    final mine = task;
    await showStudioSheet<void>(
      context,
      builder: (context) => _TaskDetail(task: mine),
    );
    return true;
  }
  final tasks = await OfficeDirectory.tasks();
  if (tasks == null || !context.mounted) return false;
  for (final item in tasks) {
    if (item.task.id != taskId) continue;
    if (item.employeeId.trim().toUpperCase() != owner) continue;
    await showStudioSheet<void>(
      context,
      builder: (context) => _ReadTask(task: item.task, person: ownerName),
    );
    return true;
  }
  return false;
}

class TasksView extends StatefulWidget {
  const TasksView({super.key});

  @override
  State<TasksView> createState() => _TasksViewState();
}

class _TasksViewState extends State<TasksView> with ReloadOnRefresh {
  /// Tasks this person gave to someone else.
  List<OfficeTask> _given = const [];
  bool _showClosedGiven = false;
  final _dailyTasks = GlobalKey<ProjectDailyTasksState>();
  DateTime _day = dateOnly(DateTime.now());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final session = SessionScope.of(context);
      if (session.filter == TaskFilter.previous ||
          session.filter == TaskFilter.upcoming) {
        session.selectFilter(TaskFilter.all);
      }
      session.checkMockLocation();
      session.reloadTasks();
      _loadGiven();
    });
  }

  Future<void> _loadGiven() async {
    final id = SessionScope.of(context).account?.employeeId ?? '';
    final given = await TaskDirectory.assignedBy(id);
    if (!mounted || given == null) return;
    final session = SessionScope.of(context);
    setState(
      () => _given = [
        for (final item in given)
          if (!session.isFutureTask(item.task)) item,
      ],
    );
  }

  Future<void> _refresh() async {
    final session = SessionScope.of(context);
    await Future.wait([
      session.reloadTasks(),
      _loadGiven(),
      _dailyTasks.currentState?.reload() ?? Future<void>.value(),
    ]);
  }

  @override
  Future<void> reloadView() => _refresh();

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    if (session.mockLocation) return const _MockBlockedTasks();
    return LayoutBuilder(
      builder: (context, constraints) {
        return Stack(
          children: [
            Column(
              children: [
                ColoredBox(
                  color: AlphaColors.black,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 14),
                    child: _TasksHeader(
                      day: _day,
                      onDay: (day) => setState(() => _day = dateOnly(day)),
                      onCopy: () => _dailyTasks.currentState?.copyVisible(),
                    ),
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    color: AlphaColors.black,
                    backgroundColor: AlphaColors.white,
                    onRefresh: _refresh,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(24, 16, 24, 96),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ProjectDailyTasks(key: _dailyTasks, day: _day),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (defaultTargetPlatform == TargetPlatform.macOS ||
                defaultTargetPlatform == TargetPlatform.windows)
              Positioned(
                right: 20,
                bottom: 16,
                child: _RoundButton(
                  icon: Icons.add,
                  bright: true,
                  onTap: () => _openComposer(context),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _openFilter(BuildContext context) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (context) => const _UserFilterPage()),
    );
  }

  Future<void> _openComposer(BuildContext context) async {
    SessionScope.of(context).selectTab(StudioTab.projects);
  }
}

class _MockBlockedTasks extends StatelessWidget {
  const _MockBlockedTasks();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'DAILY',
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
          ),
          Text('Tasks', style: AlphaType.display(48)),
          const SizedBox(height: 28),
          Text(
            SessionController.mockLocationMessage,
            style: AlphaType.body(16, color: AlphaColors.mist),
          ),
        ],
      ),
    );
  }
}

class _TasksHeader extends StatelessWidget {
  const _TasksHeader({
    required this.day,
    required this.onDay,
    required this.onCopy,
  });

  final DateTime day;
  final ValueChanged<DateTime> onDay;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${weekdayShort(day)}  ·  ${day.day} ${monthShort(day)}',
                style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
              ),
              const SizedBox(height: 2),
              Text('Tasks', style: AlphaType.display(44)),
            ],
          ),
        ),
        TaskDaySwitcher(day: day, onChanged: onDay),
        IconButton(
          tooltip: 'Copy tasks',
          onPressed: onCopy,
          icon: const Icon(Icons.copy, color: AlphaColors.white),
        ),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.onTap,
    this.bright = false,
  });

  final IconData icon;
  final VoidCallback onTap;

  /// The main action: solid white and larger.
  final bool bright;

  @override
  Widget build(BuildContext context) {
    final size = bright ? 56.0 : 44.0;
    return Material(
      color: bright ? AlphaColors.white : AlphaColors.panel,
      shape: CircleBorder(
        side: BorderSide(color: bright ? AlphaColors.white : AlphaColors.line),
      ),
      elevation: bright ? 6 : 0,
      shadowColor: AlphaColors.black,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            icon,
            size: bright ? 26 : 20,
            color: bright ? AlphaColors.black : AlphaColors.white,
          ),
        ),
      ),
    );
  }
}

/// Today's closed tasks against everything due today.
class _TodayProgress extends StatelessWidget {
  const _TodayProgress({required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final left = total - done;
    final share = total == 0 ? 0.0 : done / total;
    final caption = total == 0
        ? 'Nothing due today'
        : left == 0
        ? 'Everything for today is closed'
        : left == 1
        ? '1 task left today'
        : '$left tasks left today';
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 18, 12),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 42,
            height: 42,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: share),
              duration: AlphaMotion.rise,
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => CircularProgressIndicator(
                value: value,
                strokeWidth: 3.5,
                color: AlphaColors.white,
                backgroundColor: AlphaColors.ghost,
                strokeCap: StrokeCap.round,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  caption,
                  style: AlphaType.body(14, weight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  total == 0 ? 'Today' : '$done of $total closed today',
                  style: AlphaType.body(12, color: AlphaColors.mute),
                ),
              ],
            ),
          ),
          Text(
            total == 0 ? '—' : '${(share * 100).round()}%',
            style: AlphaType.figures(18),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.text, required this.count, this.action});

  final String text;
  final int count;

  /// Optional small control on the right.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          text.toUpperCase(),
          style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.8),
        ),
        const SizedBox(width: 8),
        Text('$count', style: AlphaType.figures(12, color: AlphaColors.mute)),
        const Spacer(),
        ?action,
      ],
    );
  }
}

enum _UserStatus { all, open, close }

class _UserFilterPage extends StatefulWidget {
  const _UserFilterPage();

  @override
  State<_UserFilterPage> createState() => _UserFilterPageState();
}

class _UserFilterPageState extends State<_UserFilterPage> {
  bool _people = false;
  bool _pickingProject = false;
  bool _pickingTeam = false;
  String? _personId;
  String? _project;
  String? _team;
  _UserStatus _status = _UserStatus.all;
  List<OfficePerson> _roster = const [];
  List<OfficeTask> _office = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final people = await OfficeDirectory.people();
    final tasks = await OfficeDirectory.tasks();
    if (!mounted) return;
    setState(() {
      _roster = people ?? const [];
      _office = tasks ?? const [];
      _loading = false;
    });
  }

  void _goBack() {
    if (_personId != null || _project != null || _team != null) {
      setState(() {
        _personId = null;
        _project = null;
        _team = null;
        _status = _UserStatus.all;
      });
      return;
    }
    if (_people || _pickingProject || _pickingTeam) {
      setState(() {
        _people = false;
        _pickingProject = false;
        _pickingTeam = false;
      });
      return;
    }
    Navigator.of(context).pop();
  }

  String _title() {
    if (_project != null) return _project!;
    if (_team != null) return _team!;
    if (_personId != null) return _nameOf(_personId!);
    if (_people) return 'Which person?';
    if (_pickingProject) return 'Which project?';
    if (_pickingTeam) return 'Which team?';
    return 'Filter';
  }

  String _nameOf(String employeeId) {
    final id = employeeId.trim().toUpperCase();
    for (final person in _roster) {
      if (person.employeeId.trim().toUpperCase() == id) return person.name;
    }
    for (final item in _office) {
      if (item.employeeId.trim().toUpperCase() != id) continue;
      final name = item.task.assignee.trim();
      if (name.isNotEmpty) return name;
    }
    return employeeId;
  }

  List<String> _projects() {
    final names = <String>[];
    void add(String raw) {
      final name = raw.trim();
      if (name.isEmpty) return;
      if (names.any((saved) => saved.toLowerCase() == name.toLowerCase())) {
        return;
      }
      names.add(name);
    }

    for (final saved in AppConst.allProjects) {
      add(saved);
    }
    for (final item in _office) {
      add(item.task.project ?? '');
    }
    names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return names;
  }

  List<String> _teams() {
    final names = <String>[];
    void add(String raw) {
      final name = raw.trim();
      if (name.isEmpty) return;
      if (names.any((saved) => saved.toLowerCase() == name.toLowerCase())) {
        return;
      }
      names.add(name);
    }

    for (final item in AppConst.departments) {
      add(item.name);
    }
    for (final person in _roster) {
      add(person.department);
    }
    names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return names;
  }

  bool _onTeam(String employeeId) {
    final team = _team?.trim().toLowerCase() ?? '';
    if (team.isEmpty) return true;
    for (final person in _roster) {
      if (person.employeeId.trim().toUpperCase() !=
          employeeId.trim().toUpperCase()) {
        continue;
      }
      return person.department.trim().toLowerCase() == team;
    }
    return false;
  }

  List<OfficeTask> _desk(SessionController session) {
    return [
      for (final item in _office)
        if (session.onDesk(item.task))
          if (_personId == null ||
              item.employeeId.trim().toUpperCase() ==
                  _personId!.trim().toUpperCase())
            if (_project == null ||
                (item.task.project?.trim().toLowerCase() ?? '') ==
                    _project!.trim().toLowerCase())
              if (_onTeam(item.employeeId)) item,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final chosen = _personId != null || _project != null || _team != null;
    return Scaffold(
      backgroundColor: AlphaColors.black,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _UserBack(onTap: _goBack),
                  const SizedBox(height: 12),
                  AlphaDisplayText(
                    _title(),
                    size: 40,
                    textAlign: TextAlign.left,
                  ),
                  if (chosen) ...[
                    const SizedBox(height: 18),
                    _statusRow(session),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
                children: [
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.only(top: 24),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: AlphaColors.white,
                        ),
                      ),
                    )
                  else if (chosen)
                    _results(session)
                  else if (_people)
                    _personList()
                  else if (_pickingProject)
                    _projectList()
                  else if (_pickingTeam)
                    _teamList()
                  else
                    _menu(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusRow(SessionController session) {
    final tasks = _desk(session);
    final open = tasks.where((item) => !item.task.done).length;
    final close = tasks.where((item) => item.task.done).length;
    return Row(
      children: [
        _UserStatusChip(
          label: 'All (${tasks.length})',
          selected: _status == _UserStatus.all,
          onTap: () => setState(() => _status = _UserStatus.all),
        ),
        const SizedBox(width: 8),
        _UserStatusChip(
          label: 'Open ($open)',
          selected: _status == _UserStatus.open,
          onTap: () => setState(() => _status = _UserStatus.open),
        ),
        const SizedBox(width: 8),
        _UserStatusChip(
          label: 'Close ($close)',
          selected: _status == _UserStatus.close,
          onTap: () => setState(() => _status = _UserStatus.close),
        ),
      ],
    );
  }

  Widget _menu() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _UserChoice(
          title: 'Person',
          detail: 'One person',
          onTap: () => setState(() => _people = true),
        ),
        _UserChoice(
          title: 'Team',
          detail: 'One team',
          onTap: () => setState(() => _pickingTeam = true),
        ),
        _UserChoice(
          title: 'Project',
          detail: 'One project',
          onTap: () => setState(() => _pickingProject = true),
        ),
      ],
    );
  }

  Widget _personList() {
    if (_roster.isEmpty) {
      return Text(
        'No one is on the list yet.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final person in _roster)
          if (!AppConst.isAdmin(person.employeeId))
            _UserChoice(
              title: person.name,
              detail: person.department.isEmpty
                  ? person.employeeId
                  : person.department,
              onTap: () => setState(() {
                _personId = person.employeeId;
                _people = false;
                _project = null;
                _team = null;
                _status = _UserStatus.all;
              }),
            ),
      ],
    );
  }

  Widget _projectList() {
    final names = _projects();
    if (names.isEmpty) {
      return Text(
        'No projects are set yet.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final name in names)
          _UserChoice(
            title: name,
            onTap: () => setState(() {
              _project = name;
              _pickingProject = false;
              _personId = null;
              _team = null;
              _status = _UserStatus.all;
            }),
          ),
      ],
    );
  }

  Widget _teamList() {
    final names = _teams();
    if (names.isEmpty) {
      return Text(
        'No teams are set yet.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final name in names)
          _UserChoice(
            title: name,
            onTap: () => setState(() {
              _team = name;
              _pickingTeam = false;
              _personId = null;
              _project = null;
              _status = _UserStatus.all;
            }),
          ),
      ],
    );
  }

  Widget _results(SessionController session) {
    final tasks = [
      for (final item in _desk(session))
        if (switch (_status) {
          _UserStatus.all => true,
          _UserStatus.open => !item.task.done,
          _UserStatus.close => item.task.done,
        })
          item,
    ];
    if (tasks.isEmpty) {
      return Text(
        'Nothing in this filter.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    final ids = <String>[];
    for (final item in tasks) {
      final id = item.employeeId.trim().toUpperCase();
      if (id.isEmpty || ids.contains(id)) continue;
      ids.add(id);
    }
    ids.sort(
      (a, b) => _nameOf(a).toLowerCase().compareTo(_nameOf(b).toLowerCase()),
    );
    final self = session.account?.employeeId.trim().toUpperCase() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final id in ids)
          _FilterPerson(
            name: _nameOf(id),
            tasks: [
              for (final item in tasks)
                if (item.employeeId.trim().toUpperCase() == id)
                  _FilterTaskName(
                    title: item.task.title,
                    done: item.task.done,
                    onTap: () => _openTask(item, self),
                  ),
            ],
          ),
      ],
    );
  }

  void _openTask(OfficeTask item, String self) {
    final own = item.employeeId.trim().toUpperCase() == self;
    showStudioSheet<void>(
      context,
      builder: (context) => own
          ? _TaskDetail(task: item.task)
          : _ReadTask(task: item.task, person: _nameOf(item.employeeId)),
    );
  }
}

class _ReadTask extends StatelessWidget {
  const _ReadTask({required this.task, required this.person});

  final WorkTask task;
  final String person;

  @override
  Widget build(BuildContext context) {
    final assigned = assignedByLine(task.assignedBy);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text(
            taskStatusLabel(task.boardStatus).toUpperCase(),
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
          ),
          const SizedBox(height: 8),
          AlphaDisplayText(task.title, size: 34),
          const SizedBox(height: 16),
          Text(person, style: AlphaType.body(16, weight: FontWeight.w700)),
          if (task.project != null && task.project!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              task.project!,
              style: AlphaType.body(14, color: AlphaColors.mist),
            ),
          ],
          if (assigned != null) ...[
            const SizedBox(height: 12),
            Text(assigned, style: AlphaType.body(14, weight: FontWeight.w700)),
          ],
          if (task.pendingReason != null &&
              task.pendingReason!.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Still open: ${task.pendingReason}',
              style: AlphaType.body(14, color: AlphaColors.mist),
            ),
          ],
          const SizedBox(height: 20),
          TaskNotes(comments: task.comments),
        ],
      ),
    );
  }
}

class _UserBack extends StatelessWidget {
  const _UserBack({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(side: BorderSide(color: AlphaColors.line)),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: const SizedBox(
          width: 36,
          height: 36,
          child: Icon(Icons.arrow_back, size: 18, color: AlphaColors.white),
        ),
      ),
    );
  }
}

class _UserChoice extends StatelessWidget {
  const _UserChoice({required this.title, required this.onTap, this.detail});

  final String title;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AlphaColors.black,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AlphaColors.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  textAlign: TextAlign.left,
                  style: AlphaType.body(16, weight: FontWeight.w700),
                ),
                if (detail != null && detail!.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail!,
                    textAlign: TextAlign.left,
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
}

class _UserStatusChip extends StatelessWidget {
  const _UserStatusChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AlphaMotion.press,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AlphaColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AlphaColors.white : AlphaColors.line,
          ),
        ),
        child: Text(
          label,
          style: AlphaType.body(
            13,
            color: selected ? AlphaColors.black : AlphaColors.white,
            weight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _FilterPerson extends StatelessWidget {
  const _FilterPerson({required this.name, required this.tasks});

  final String name;
  final List<Widget> tasks;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AlphaColors.panel,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AlphaColors.line),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      textAlign: TextAlign.left,
                      style: AlphaType.body(18, weight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    '${tasks.length}',
                    style: AlphaType.figures(16, color: AlphaColors.mist),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Divider(height: 1, color: AlphaColors.line),
              const SizedBox(height: 4),
              ...tasks,
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterTaskName extends StatelessWidget {
  const _FilterTaskName({
    required this.title,
    required this.done,
    required this.onTap,
  });

  final String title;
  final bool done;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 0, 10),
          child: Text(
            title,
            textAlign: TextAlign.left,
            style:
                AlphaType.body(
                  16,
                  weight: FontWeight.w600,
                  color: done ? AlphaColors.mute : AlphaColors.white,
                ).copyWith(
                  decoration: done
                      ? TextDecoration.lineThrough
                      : TextDecoration.none,
                  decorationColor: AlphaColors.mute,
                ),
          ),
        ),
      ),
    );
  }
}

const _userFilters = [TaskFilter.all, TaskFilter.open, TaskFilter.done];

class _Filters extends StatelessWidget {
  const _Filters({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AlphaColors.panel,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AlphaColors.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final filter in _userFilters)
              _FilterChip(
                label: switch (filter) {
                  TaskFilter.all => 'All',
                  TaskFilter.open => 'Open',
                  TaskFilter.done => 'Done',
                  TaskFilter.previous || TaskFilter.upcoming => '',
                },
                count: session.countFor(filter),
                selected: session.filter == filter,
                onTap: () => session.selectFilter(filter),
              ),
          ],
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: AlphaMotion.press,
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AlphaColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: AlphaType.body(
                13,
                color: selected ? AlphaColors.black : AlphaColors.mist,
                weight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '$count',
              style: AlphaType.figures(12, color: AlphaColors.mute),
            ),
          ],
        ),
      ),
    );
  }
}

void _toggleTask(BuildContext context, String id) {
  if (SessionScope.of(context).toggleTask(id)) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      backgroundColor: AlphaColors.ink,
      content: Text(
        SessionController.closedTaskMessage,
        style: AlphaType.body(14),
      ),
    ),
  );
}

String _aboutLabelOf(WorkTask task) {
  final label = task.timeLabel.trim();
  if (label.toLowerCase().startsWith('about ')) return label;
  return '';
}

/// Tasks you assigned to other people, so you can follow them.
class _GivenSection extends StatelessWidget {
  const _GivenSection({
    required this.tasks,
    required this.showClosed,
    required this.onToggleClosed,
  });

  final List<OfficeTask> tasks;
  final bool showClosed;
  final VoidCallback onToggleClosed;

  @override
  Widget build(BuildContext context) {
    final open = [
      for (final item in tasks)
        if (!item.task.done) item,
    ];
    final closed = tasks.length - open.length;
    final shown = showClosed ? tasks : open;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionLabel(
          text: 'Assigned by you',
          count: open.length,
          action: closed == 0
              ? null
              : GestureDetector(
                  onTap: onToggleClosed,
                  behavior: HitTestBehavior.opaque,
                  child: Text(
                    showClosed ? 'Hide closed' : 'Show $closed closed',
                    style: AlphaType.body(
                      12,
                      color: AlphaColors.mute,
                      weight: FontWeight.w700,
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 10),
        if (shown.isEmpty)
          Text(
            'Everything you assigned is closed.',
            style: AlphaType.body(13, color: AlphaColors.mute),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: AlphaColors.panel,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AlphaColors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var index = 0; index < shown.length; index++) ...[
                  if (index > 0)
                    const Divider(
                      height: 1,
                      indent: 62,
                      color: AlphaColors.line,
                    ),
                  _GivenCard(item: shown[index]),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _GivenCard extends StatelessWidget {
  const _GivenCard({required this.item});

  final OfficeTask item;

  @override
  Widget build(BuildContext context) {
    final task = item.task;
    final person = task.assignee.trim().isEmpty
        ? item.employeeId
        : task.assignee.trim();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => showStudioSheet<void>(
          context,
          builder: (context) => _ReadTask(task: task, person: person),
        ),
        child: Opacity(
          opacity: task.done ? 0.55 : 1,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AlphaColors.ink,
                    border: Border.all(color: AlphaColors.line),
                  ),
                  child: Text(
                    initialsOf(person),
                    style: AlphaType.mark(11, tracking: 0.6),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style:
                            AlphaType.body(
                              15,
                              weight: FontWeight.w700,
                              color: task.done
                                  ? AlphaColors.mute
                                  : AlphaColors.white,
                            ).copyWith(
                              decoration: task.done
                                  ? TextDecoration.lineThrough
                                  : TextDecoration.none,
                              decorationColor: AlphaColors.mute,
                            ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          person,
                          priorityLabel(task.priority),
                          if (task.onDate != null) formatDay(task.onDate!),
                        ].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(12, color: AlphaColors.mute),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: task.done ? Colors.transparent : AlphaColors.white,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: task.done ? AlphaColors.line : AlphaColors.white,
                    ),
                  ),
                  child: Text(
                    task.done ? 'DONE' : 'OPEN',
                    style: AlphaType.mark(
                      9,
                      tracking: 1.1,
                      color: task.done ? AlphaColors.mute : AlphaColors.black,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Hides "Assigned by Team Lead" on a team lead's own task.
String? _leadOwnLine(BuildContext context, String? assignedBy) {
  final line = assignedByLine(assignedBy);
  if (line == null) return null;
  if (SessionScope.of(context).isCare && line == 'Assigned by Team Lead') {
    return null;
  }
  return line;
}

class _AssignedBy extends StatelessWidget {
  const _AssignedBy(this.assignedBy);

  final String? assignedBy;

  @override
  Widget build(BuildContext context) {
    final line = assignedByLine(assignedBy);
    if (line == null) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AlphaColors.white,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.person_outline, size: 12, color: AlphaColors.black),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AlphaType.body(
                11,
                color: AlphaColors.black,
                weight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Lane extends StatelessWidget {
  const _Lane({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AlphaColors.ghost),
      ),
      child: Text(
        label.toUpperCase(),
        style: AlphaType.body(10, tracking: 1.1, weight: FontWeight.w700),
      ),
    );
  }
}

class _EmptyTasks extends StatelessWidget {
  const _EmptyTasks({required this.filter});

  final TaskFilter filter;

  @override
  Widget build(BuildContext context) {
    final (icon, title, detail) = switch (filter) {
      TaskFilter.open => (
        Icons.check_circle_outline,
        'All clear.',
        'Nothing open. Enjoy the quiet.',
      ),
      TaskFilter.done => (
        Icons.radio_button_unchecked,
        'Nothing closed yet.',
        'Tap the circle on a task to close it.',
      ),
      _ => (
        Icons.inbox_outlined,
        'No tasks yet.',
        'Tap + to add one for yourself or a teammate.',
      ),
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AlphaColors.ink,
              border: Border.all(color: AlphaColors.line),
            ),
            child: Icon(icon, color: AlphaColors.mist, size: 24),
          ),
          const SizedBox(height: 14),
          Text(title, style: AlphaType.display(26)),
          const SizedBox(height: 6),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: AlphaType.body(13, color: AlphaColors.mute),
          ),
        ],
      ),
    );
  }
}

class _TaskDetail extends StatelessWidget {
  const _TaskDetail({required this.task});

  final WorkTask task;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final current = session.tasks.firstWhere(
      (item) => item.id == task.id,
      orElse: () => task,
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Wrap(
            spacing: 6,
            children: [
              if (current.lane.isNotEmpty) _Lane(label: current.lane),
              if (current.project != null && current.project!.isNotEmpty)
                _Lane(label: current.project!),
              _Lane(label: priorityLabel(current.priority)),
            ],
          ),
          const SizedBox(height: 14),
          AlphaDisplayText(current.title, size: 34),
          if (_leadOwnLine(context, current.assignedBy) != null) ...[
            const SizedBox(height: 10),
            _AssignedBy(current.assignedBy),
          ],
          const SizedBox(height: 8),
          Text(
            _aboutLabelOf(current).isEmpty
                ? current.assignee
                : '${_aboutLabelOf(current)}  ·  ${current.assignee}',
            style: AlphaType.body(13, color: AlphaColors.mute),
          ),
          const SizedBox(height: 14),
          Text(
            current.detail,
            style: AlphaType.body(15, color: AlphaColors.mist),
          ),
          if (current.pendingReason != null) ...[
            const SizedBox(height: 10),
            Text(
              'Still open: ${current.pendingReason}',
              style: AlphaType.body(14, color: AlphaColors.mist),
            ),
          ],
          const SizedBox(height: 18),
          TaskStatusPicker(
            status: current.boardStatus,
            onSelected: (status) {
              if (session.setTaskStatus(current.id, status)) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: AlphaColors.ink,
                  content: Text(
                    SessionController.closedTaskMessage,
                    style: AlphaType.body(14),
                  ),
                ),
              );
            },
          ),
          if (!current.done) ...[
            const SizedBox(height: 18),
            Text(
              'HAND OFF',
              style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final person in session.roster)
                  _PersonChip(
                    label: person.name.split(' ').first,
                    selected: current.assignee == person.name,
                    onTap: () => session.reassignTask(current.id, person.name),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          TaskNotes(comments: current.comments),
          const SizedBox(height: 10),
          _CommentField(taskId: current.id),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: Material(
              color: current.done ? Colors.transparent : AlphaColors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: AlphaColors.white),
              ),
              child: InkWell(
                onTap: () => _toggleTask(context, current.id),
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    current.done ? 'REOPEN' : 'MARK DONE',
                    textAlign: TextAlign.center,
                    style: AlphaType.mark(
                      12,
                      color: current.done
                          ? AlphaColors.white
                          : AlphaColors.black,
                      tracking: 1.6,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (session.isFutureTask(current)) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: Material(
                color: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: AlphaColors.line),
                ),
                child: InkWell(
                  onTap: () {
                    final removed = session.deleteFutureTask(current.id);
                    if (!removed || !context.mounted) return;
                    Navigator.of(context).pop();
                  },
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'DELETE',
                      textAlign: TextAlign.center,
                      style: AlphaType.mark(12, tracking: 1.6),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class TaskComposer extends StatefulWidget {
  const TaskComposer({super.key, this.task, this.day});

  final WorkTask? task;
  final DateTime? day;

  @override
  State<TaskComposer> createState() => _TaskComposerState();
}

class _CommentField extends StatefulWidget {
  const _CommentField({required this.taskId});

  final String taskId;

  @override
  State<_CommentField> createState() => _CommentFieldState();
}

class _CommentFieldState extends State<_CommentField> {
  final _body = TextEditingController();

  @override
  void initState() {
    super.initState();
    _body.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  void _send() {
    final text = _body.text.trim();
    if (text.isEmpty) return;
    SessionScope.of(context).addComment(widget.taskId, text);
    _body.clear();
  }

  @override
  Widget build(BuildContext context) {
    final ready = _body.text.trim().isNotEmpty;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: TextField(
            controller: _body,
            minLines: 1,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.send,
            keyboardType: TextInputType.text,
            style: AlphaType.body(15),
            decoration: const InputDecoration(hintText: 'Add a note'),
            onSubmitted: (_) => _send(),
          ),
        ),
        const SizedBox(width: 8),
        Material(
          color: ready ? AlphaColors.white : AlphaColors.ghost,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: ready ? _send : null,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                Icons.arrow_upward,
                size: 20,
                color: ready ? AlphaColors.black : AlphaColors.mute,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The notes left on a task, oldest first.
class TaskNotes extends StatelessWidget {
  const TaskNotes({super.key, required this.comments});

  final List<TaskComment> comments;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          comments.isEmpty ? 'NOTES' : 'NOTES  ·  ${comments.length}',
          style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
        ),
        const SizedBox(height: 10),
        if (comments.isEmpty)
          Text(
            'No notes yet.',
            style: AlphaType.body(13, color: AlphaColors.mute),
          )
        else
          for (final comment in comments)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                decoration: BoxDecoration(
                  color: AlphaColors.panel,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AlphaColors.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      comment.author.trim().isEmpty
                          ? 'Someone'
                          : comment.author.trim(),
                      style: AlphaType.body(
                        12,
                        color: AlphaColors.mute,
                        weight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(comment.body, style: AlphaType.body(14, height: 1.4)),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

class _PersonChip extends StatelessWidget {
  const _PersonChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AlphaColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AlphaColors.white : AlphaColors.line,
          ),
        ),
        child: Text(
          label,
          style: AlphaType.body(
            13,
            color: selected ? AlphaColors.black : AlphaColors.white,
            weight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _TaskComposerState extends State<TaskComposer> {
  final _title = TextEditingController();
  TaskPriority _priority = TaskPriority.normal;
  String? _project;
  DateTime _day = dateOnly(DateTime.now());
  String? _estimate;
  bool _custom = false;
  Duration? _customDuration;
  String? _kept;

  static const _estimates = [
    '15 min',
    '30 min',
    '1 hour',
    '2 hours',
    '4 hours',
    '1 day',
  ];

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    if (task != null) {
      _title.text = task.title;
      _priority = task.priority;
      _project = task.project;
      _day = _keptDay(task.onDate);
      _readAbout(task.timeLabel);
    } else {
      _day = _keptDay(widget.day);
    }
    _title.addListener(() => setState(() {}));
  }

  void _readAbout(String label) {
    var raw = label.trim();
    if (raw.toLowerCase().startsWith('about ')) {
      raw = raw.substring(6).trim();
    }
    for (final estimate in _estimates) {
      if (estimate.toLowerCase() == raw.toLowerCase()) {
        _estimate = estimate;
        _custom = false;
        return;
      }
    }
    if (raw.isEmpty) return;
    _custom = true;
    _kept = label.trim();
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool get _later => !isSameDay(_day, dateOnly(DateTime.now()));

  DateTime _keptDay(DateTime? planned) {
    final today = dateOnly(DateTime.now());
    if (planned == null) return today;
    final day = dateOnly(planned);
    return day.isBefore(today) ? today : day;
  }

  List<String> get _projectOptions {
    final names = <String>[...AppConst.allProjects];
    final current = _project?.trim() ?? '';
    if (current.isNotEmpty &&
        !names.any((name) => name.toLowerCase() == current.toLowerCase())) {
      names.insert(0, current);
    }
    return names;
  }

  String get _aboutLabel {
    if (_custom && _customDuration != null) {
      return 'About ${_formatDuration(_customDuration!)}';
    }
    if (_custom && _kept != null) return _kept!;
    final estimate = _estimate;
    if (estimate == null) return '';
    return 'About $estimate';
  }

  String get _customChip {
    if (_custom && _customDuration != null) {
      return _formatDuration(_customDuration!);
    }
    final kept = _kept;
    if (_custom && kept != null) {
      return kept.toLowerCase().startsWith('about ')
          ? kept.substring(6).trim()
          : kept;
    }
    return 'Custom';
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    if (hours == 0) return '$minutes min';
    if (minutes == 0) return hours == 1 ? '1 hour' : '$hours hours';
    final hourLabel = hours == 1 ? '1 hour' : '$hours hours';
    return '$hourLabel $minutes min';
  }

  Future<void> _pickCustom() async {
    var picked = _customDuration ?? const Duration(hours: 1);
    final saved = await showDialog<Duration>(
      context: context,
      builder: (context) {
        return Dialog(
          backgroundColor: AlphaColors.black,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: const BorderSide(color: AlphaColors.line),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ABOUT', style: AlphaType.mark(12, tracking: 1.4)),
                const SizedBox(height: 8),
                SizedBox(
                  height: 180,
                  child: cupertino.CupertinoTheme(
                    data: cupertino.CupertinoThemeData(
                      brightness: Brightness.dark,
                      textTheme: cupertino.CupertinoTextThemeData(
                        pickerTextStyle: AlphaType.body(22),
                      ),
                    ),
                    child: cupertino.CupertinoTimerPicker(
                      mode: cupertino.CupertinoTimerPickerMode.hm,
                      initialTimerDuration: picked,
                      backgroundColor: AlphaColors.black,
                      onTimerDurationChanged: (value) => picked = value,
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () =>
                        Navigator.of(context)
                            .pop(picked == Duration.zero ? null : picked),
                    child: Text(
                      'SET',
                      style: AlphaType.mark(13, tracking: 1.2),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || saved == null || saved == Duration.zero) return;
    setState(() {
      _custom = true;
      _customDuration = saved;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ready = _title.text.trim().isNotEmpty;
    final editing = widget.task != null;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Row(
            children: [
              Expanded(
                child: Text(
                  editing ? 'Edit task' : 'New task',
                  style: AlphaType.display(36),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                tooltip: 'Close',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                icon: const Icon(
                  Icons.close,
                  color: AlphaColors.white,
                  size: 22,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            autofocus: true,
            minLines: 3,
            maxLines: 3,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            textCapitalization: TextCapitalization.sentences,
            textAlignVertical: TextAlignVertical.top,
            style: AlphaType.body(16),
            decoration: const InputDecoration(
              hintText: 'What needs doing?',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'ABOUT  ·  OPTIONAL',
            style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final estimate in _estimates) ...[
                  _PersonChip(
                    label: estimate,
                    selected: !_custom && _estimate == estimate,
                    onTap: () => setState(() {
                      _custom = false;
                      _estimate = estimate;
                    }),
                  ),
                  const SizedBox(width: 8),
                ],
                _PersonChip(
                  label: _customChip,
                  selected: _custom,
                  onTap: _pickCustom,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'PRIORITY',
            style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final priority in TaskPriority.values)
                _PersonChip(
                  label: priorityLabel(priority),
                  selected: _priority == priority,
                  onTap: () => setState(() => _priority = priority),
                ),
            ],
          ),
          if (_projectOptions.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'PROJECT',
              style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _PersonChip(
                  label: 'None',
                  selected: _project == null || _project!.trim().isEmpty,
                  onTap: () => setState(() => _project = null),
                ),
                for (final name in _projectOptions)
                  _PersonChip(
                    label: name,
                    selected: _project?.toLowerCase() == name.toLowerCase(),
                    onTap: () => setState(() => _project = name),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: Material(
              color: ready ? AlphaColors.white : AlphaColors.ghost,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                onTap: ready
                    ? () {
                        final session = SessionScope.of(context);
                        final existing = widget.task;
                        if (existing == null) {
                          session.addTask(
                            title: _title.text,
                            lane: '',
                            priority: _priority,
                            dueLabel: _aboutLabel,
                            project: _project,
                            onDate: _later ? _day : null,
                          );
                        } else {
                          session.updateTask(
                            id: existing.id,
                            title: _title.text,
                            priority: _priority,
                            dueLabel: _aboutLabel,
                            project: _project,
                            onDate: _later ? _day : null,
                            clearOnDate: !_later,
                          );
                        }
                        Navigator.pop(context);
                      }
                    : null,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    editing
                        ? 'SAVE'
                        : _later
                        ? 'SCHEDULE'
                        : 'ADD TO TODAY',
                    textAlign: TextAlign.center,
                    style: AlphaType.mark(
                      12,
                      color: ready ? AlphaColors.black : AlphaColors.mute,
                      tracking: 1.6,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
