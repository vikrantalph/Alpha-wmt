import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' as cupertino;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/activity_log.dart';
import '../../../data/firestore/office_directory.dart';
import '../../../data/firestore/task_directory.dart';
import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../session/session_controller.dart';
import '../../core/widgets/sheets.dart';
import '../tasks/tasks_view.dart' show TaskNotes;
import '../tasks/project_daily_tasks.dart';
import '../tasks/task_board.dart';

enum _TaskFilter {
  all,
  person,
  team,
  project,
  closed,
  open,
  teamClosed,
  teamOpen,
}

enum _Status { all, open, done }

enum _LeadChip { all, personal, team, given, open, close }

class AdminTasksView extends StatefulWidget {
  const AdminTasksView({super.key, this.departments});

  /// When set, only people in these departments are shown.
  final List<String>? departments;

  @override
  State<AdminTasksView> createState() => _AdminTasksViewState();
}

/// Lets anyone give a task to themselves or anyone in the studio.
/// Returns true when a task was saved.
Future<bool> showAssignTaskSheet(
  BuildContext context, {
  String? project,
}) async {
  final account = SessionScope.of(context).account;
  if (account == null || account.employeeId.trim().isEmpty) return false;
  final people = await OfficeDirectory.people();
  if (!context.mounted) return false;
  if (people == null || people.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(
          people == null
              ? 'The studio list was not loaded.'
              : 'No one is on the studio list.',
          style: AlphaType.body(14),
        ),
      ),
    );
    return false;
  }
  final id = account.employeeId.trim();
  final name = account.name.trim().isEmpty ? id : account.name.trim();
  final names = <String>[
    for (final item in AppConst.departments) item.name,
    for (final person in people)
      if (person.department.trim().isNotEmpty) person.department,
  ];
  final seen = <String>{};
  final departments = [
    for (final item in names)
      if (seen.add(item.trim().toLowerCase())) item.trim(),
  ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  var me = OfficePerson(
    employeeId: id,
    name: name,
    blocked: false,
    deviceLocked: false,
    department: SessionScope.of(context).department,
  );
  for (final person in people) {
    if (person.employeeId.trim().toUpperCase() == id.toUpperCase()) {
      me = person;
    }
  }
  final added = await showStudioSheet<bool>(
    context,
    builder: (context) => _AssignTask(
      people: people,
      departments: departments,
      self: me,
      assigner: me,
      initialProject: project,
    ),
  );
  return added == true;
}

class _AdminTasksViewState extends State<AdminTasksView> with ReloadOnRefresh {
  final _dailyTasks = GlobalKey<ProjectDailyTasksState>();
  final _search = TextEditingController();
  DateTime _day = dateOnly(DateTime.now());
  List<OfficePerson> _people = const [];
  List<OfficeTask> _tasks = const [];
  _TaskFilter _filter = _TaskFilter.all;
  _Status _status = _Status.all;
  _LeadChip _lead = _LeadChip.all;
  String? _department;
  String? _personId;
  String? _projectName;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SessionScope.of(context).checkMockLocation();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Future<void> reloadView() async {
    await Future.wait([
      _load(),
      _dailyTasks.currentState?.reload() ?? Future<void>.value(),
    ]);
  }

  Future<void> _load() async {
    final people = await OfficeDirectory.people();
    final tasks = await OfficeDirectory.tasks();
    if (!mounted) return;
    if (people == null || tasks == null) {
      setState(() {
        _loading = false;
        _error = 'Tasks were not loaded.';
      });
      return;
    }
    final everyone = [...people];
    _includeSelf(everyone);
    final known = {
      for (final person in everyone) person.employeeId.trim().toUpperCase(),
    };
    final me =
        SessionScope.of(context).account?.employeeId.trim().toUpperCase() ?? '';
    // Team leads only keep their own desk: people on their teams, plus
    // anything they personally assigned to someone else.
    final teamIds = <String>{
      if (me.isNotEmpty) me,
      for (final person in everyone)
        if (_inScope(person.department)) person.employeeId.trim().toUpperCase(),
    };
    setState(() {
      _loading = false;
      _error = null;
      _people = everyone;
      _tasks = [
        for (final item in tasks)
          if (!_isLater(item.task) &&
              (_isToday(item.task) || _completedToday(item.task)) &&
              (widget.departments == null
                  ? known.contains(item.employeeId.trim().toUpperCase())
                  : teamIds.contains(item.employeeId.trim().toUpperCase()) ||
                        (me.isNotEmpty &&
                            item.task.assignedById?.trim().toUpperCase() ==
                                me)))
            item,
      ];
      if (_department != null &&
          !_everyDepartmentName(everyone).any(_sameDepartment)) {
        _department = null;
        if (_filter == _TaskFilter.team ||
            _filter == _TaskFilter.teamClosed ||
            _filter == _TaskFilter.teamOpen) {
          _filter = widget.departments == null
              ? _TaskFilter.all
              : _TaskFilter.team;
        }
      }
      if (_personId != null &&
          !known.contains(_personId!.trim().toUpperCase())) {
        _personId = null;
        if (_filter == _TaskFilter.person) {
          _filter = widget.departments == null
              ? _TaskFilter.all
              : _TaskFilter.team;
        }
      }
    });
  }

  void _includeSelf(List<OfficePerson> team) {
    final self = _self;
    if (self == null) return;
    final id = self.employeeId.trim().toUpperCase();
    if (team.any((person) => person.employeeId.trim().toUpperCase() == id)) {
      return;
    }
    team.add(self);
  }

  OfficePerson? get _self {
    if (widget.departments == null) return null;
    final account = SessionScope.of(context).account;
    if (account == null || account.employeeId.trim().isEmpty) return null;
    final id = account.employeeId.trim();
    for (final person in _people) {
      if (person.employeeId.trim().toUpperCase() == id.toUpperCase()) {
        return person;
      }
    }
    final led = widget.departments!;
    return OfficePerson(
      employeeId: id,
      name: account.name.trim().isEmpty ? id : account.name.trim(),
      blocked: false,
      deviceLocked: false,
      department: led.isEmpty ? '' : led.first,
    );
  }

  bool _inScope(String department) {
    final names = widget.departments;
    if (names == null) return true;
    final value = department.trim().toLowerCase();
    return names.any((name) => name.trim().toLowerCase() == value);
  }

  String _name(String employeeId) {
    for (final person in _people) {
      if (_sameId(person.employeeId, employeeId)) return person.name;
    }
    return employeeId;
  }

  bool _sameDepartment(String name) {
    return name.trim().toLowerCase() == _department?.trim().toLowerCase();
  }

  List<OfficePerson> get _ownMembers {
    final selfId = _self?.employeeId.trim().toUpperCase() ?? '';
    final members = [
      for (final person in _people)
        if (_inScope(person.department) &&
            person.employeeId.trim().toUpperCase() != selfId)
          person,
    ];
    members.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return members;
  }

  List<OfficePerson> get _assignable {
    final people = [..._ownMembers];
    final self = _self;
    if (self == null) return people;
    final id = self.employeeId.trim().toUpperCase();
    if (!people.any((person) => person.employeeId.trim().toUpperCase() == id)) {
      people.insert(0, self);
    }
    return people;
  }

  bool _onOwnTeam(String employeeId) {
    if (_isSelf(employeeId)) return true;
    final id = employeeId.trim().toUpperCase();
    for (final person in _people) {
      if (person.employeeId.trim().toUpperCase() != id) continue;
      return _inScope(person.department);
    }
    return false;
  }

  List<String> _everyDepartmentName(List<OfficePerson> people) {
    final names = <String>[
      for (final item in AppConst.departments) item.name,
      for (final person in people)
        if (person.department.trim().isNotEmpty) person.department,
    ];
    final seen = <String>{};
    final unique = <String>[];
    for (final name in names) {
      final key = name.trim().toLowerCase();
      if (key.isEmpty || !seen.add(key)) continue;
      unique.add(name.trim());
    }
    unique.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return unique;
  }

  List<OfficePerson> get _filteredPeople {
    return switch (_filter) {
      _TaskFilter.person => [
        for (final person in _people)
          if (person.employeeId == _personId) person,
      ],
      _TaskFilter.team || _TaskFilter.teamClosed || _TaskFilter.teamOpen => [
        for (final person in _people)
          if (_department != null && _sameDepartment(person.department)) person,
      ],
      _ => _people,
    };
  }

  bool _sameProject(String? name) {
    final selected = _projectName?.trim().toLowerCase() ?? '';
    if (selected.isEmpty) return false;
    return (name?.trim().toLowerCase() ?? '') == selected;
  }

  List<String> get _projectNames {
    final names = <String>[...AppConst.allProjects];
    for (final item in _tasks) {
      final name = item.task.project?.trim() ?? '';
      if (name.isEmpty) continue;
      if (names.any((saved) => saved.toLowerCase() == name.toLowerCase())) {
        continue;
      }
      names.add(name);
    }
    names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return names;
  }

  bool _sameId(String left, String? right) {
    if (right == null) return false;
    return left.trim().toUpperCase() == right.trim().toUpperCase();
  }

  bool _inDepartment(String employeeId) {
    final department = _department;
    if (department == null) return false;
    for (final person in _people) {
      if (!_sameId(person.employeeId, employeeId)) continue;
      return _sameDepartment(person.department);
    }
    return false;
  }

  /// Own team, or a task this lead gave to someone outside it.
  bool _onLeadDesk(OfficeTask item) {
    return _onOwnTeam(item.employeeId) || _byMe(item);
  }

  bool _matchesScope(OfficeTask item) {
    return switch (_filter) {
      _TaskFilter.person => _sameId(item.employeeId, _personId),
      _TaskFilter.team || _TaskFilter.teamClosed || _TaskFilter.teamOpen =>
        _department == null
            ? _onOwnTeam(item.employeeId)
            : _inDepartment(item.employeeId),
      _TaskFilter.project => _sameProject(item.task.project),
      _TaskFilter.all ||
      _TaskFilter.open ||
      _TaskFilter.closed => widget.departments == null || _onLeadDesk(item),
    };
  }

  /// Planned for a day after today; kept off the list until that day.
  static bool _isLater(WorkTask task) {
    final planned = task.onDate;
    if (planned == null) return false;
    return dateOnly(planned).isAfter(dateOnly(DateTime.now()));
  }

  /// Admin and team lead desks show only tasks that belong to today,
  /// whether they are still open or already completed.
  static bool _isToday(WorkTask task) {
    final now = DateTime.now();
    final planned = task.onDate;
    if (planned != null) return isSameDay(planned, now);
    final created = task.createdOn;
    if (created != null) return isSameDay(created, now);
    return task.today;
  }

  static bool _completedToday(WorkTask task) {
    final completed = task.completedOn;
    return task.done &&
        completed != null &&
        isSameDay(completed, DateTime.now());
  }

  bool _isUpcoming(WorkTask task) {
    final planned = task.onDate;
    if (planned == null || task.done) return false;
    return dateOnly(planned).isAfter(dateOnly(DateTime.now()));
  }

  bool _keeps(OfficeTask item) {
    if (widget.departments != null) {
      if (!_leadMatch(item, _lead)) return false;
      return _matchesScope(item);
    }
    if (!_matchesScope(item)) return false;
    final done = item.task.done;
    return switch (_status) {
      _Status.all => true,
      _Status.open => !done && !_isUpcoming(item.task),
      _Status.done => done,
    };
  }

  bool _leadMatch(OfficeTask item, _LeadChip chip) {
    final self = _isSelf(item.employeeId);
    final task = item.task;
    return switch (chip) {
      _LeadChip.all => _onLeadDesk(item),
      _LeadChip.personal => self,
      _LeadChip.team => _onOwnTeam(item.employeeId),
      _LeadChip.given => _byMe(item),
      _LeadChip.open => _onLeadDesk(item) && !task.done && !_isUpcoming(task),
      _LeadChip.close => _onLeadDesk(item) && task.done,
    };
  }

  /// True when the signed-in person gave [item] to someone else.
  bool _byMe(OfficeTask item) {
    final me =
        SessionScope.of(context).account?.employeeId.trim().toUpperCase() ?? '';
    if (me.isEmpty || _sameId(item.employeeId, me)) return false;
    return item.task.assignedById?.trim().toUpperCase() == me;
  }

  int _leadCount(_LeadChip chip) {
    return _tasks.where((item) => _leadMatch(item, chip)).length;
  }

  void _selectLead(_LeadChip chip) {
    setState(() {
      _lead = chip;
      _filter = _TaskFilter.all;
      _personId = null;
      _department = null;
      _projectName = null;
    });
  }

  List<OfficeTask> get _scoped {
    return [
      for (final item in _tasks)
        if (_matchesScope(item)) item,
    ];
  }

  List<OfficeTask> get _visible {
    return [
      for (final item in _tasks)
        if (_keeps(item)) item,
    ];
  }

  List<String> get _ids {
    final ids = {for (final item in _visible) item.employeeId};
    final ordered = ids.toList();
    ordered.sort((a, b) {
      if (widget.departments != null) {
        final aSelf = _isSelf(a);
        final bSelf = _isSelf(b);
        if (aSelf != bSelf) return aSelf ? -1 : 1;
      }
      return _name(a).toLowerCase().compareTo(_name(b).toLowerCase());
    });
    return ordered;
  }

  Future<void> _openComposer() async {
    SessionScope.of(context).selectTab(StudioTab.projects);
  }

  Future<void> _close(OfficeTask item) async {
    final session = SessionScope.of(context);
    // Admin and team leads may reopen desk tasks past the punch-out lock.
    if (item.task.done && !session.canReopen(item.task) && !_canToggle(item)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AlphaColors.ink,
          content: Text(
            SessionController.closedTaskMessage,
            style: AlphaType.body(14),
          ),
        ),
      );
      return;
    }
    final done = !item.task.done;
    final saved = await TaskDirectory.updateFor(
      employeeId: item.employeeId,
      previousEmployeeId: item.employeeId,
      task: item.task.copyWith(done: done, clearPending: done),
    );
    if (!mounted) return;
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AlphaColors.ink,
          content: Text('The task was not closed.', style: AlphaType.body(14)),
        ),
      );
      return;
    }
    final account = SessionScope.of(context).account;
    if (account != null) {
      final me = account.name.trim().isEmpty
          ? account.employeeId
          : account.name.trim();
      final name = _name(item.employeeId);
      unawaited(
        ActivityLog.record(
          kind: done ? ActivityKind.taskClosed : ActivityKind.taskReopened,
          text: _isSelf(item.employeeId)
              ? '$me ${done ? 'closed' : 'reopened'} "${item.task.title}".'
              : '$me ${done ? 'closed' : 'reopened'} "${item.task.title}" for $name.',
          actorId: account.employeeId,
          actorName: me,
          targetId: item.employeeId,
          targetName: name,
          ref: item.task.id,
        ),
      );
    }
    SessionScope.of(context).markTaskDone(item.task.id, done: done);
    await _load();
  }

  Future<void> _move(OfficeTask item, TaskStatus status) async {
    if (!_canToggle(item) || item.task.boardStatus == status) return;
    final session = SessionScope.of(context);
    if (item.task.done &&
        status != TaskStatus.done &&
        !session.canReopen(item.task) &&
        !_canToggle(item)) {
      return;
    }
    final updated = item.task.copyWith(
      status: status,
      clearPending: status == TaskStatus.done,
    );
    final saved = await TaskDirectory.updateFor(
      employeeId: item.employeeId,
      previousEmployeeId: item.employeeId,
      task: updated,
    );
    if (!mounted) return;
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AlphaColors.ink,
          content: Text(
            'The task status was not saved.',
            style: AlphaType.body(14),
          ),
        ),
      );
      return;
    }
    final account = session.account;
    if (account != null) {
      final me = account.name.trim().isEmpty
          ? account.employeeId
          : account.name.trim();
      final name = _name(item.employeeId);
      final label = taskStatusLabel(status);
      final whose = _isSelf(item.employeeId) ? '' : ' for $name';
      unawaited(
        ActivityLog.record(
          kind: status == TaskStatus.done
              ? ActivityKind.taskClosed
              : item.task.done
              ? ActivityKind.taskReopened
              : ActivityKind.taskAdded,
          text: status == TaskStatus.done
              ? '$me closed "${item.task.title}"$whose.'
              : '$me moved "${item.task.title}" to $label$whose.',
          actorId: account.employeeId,
          actorName: me,
          targetId: item.employeeId,
          targetName: name,
          ref: item.task.id,
        ),
      );
    }
    if (_isSelf(item.employeeId)) {
      await session.reloadTasks();
    }
    await _load();
  }

  bool _isSelf(String employeeId) {
    final self = _self?.employeeId.trim().toUpperCase() ?? '';
    return self.isNotEmpty && employeeId.trim().toUpperCase() == self;
  }

  bool _someoneElseFuture(OfficeTask item) {
    if (widget.departments == null || _isSelf(item.employeeId)) return false;
    final planned = item.task.onDate;
    if (planned == null) return false;
    return dateOnly(planned).isAfter(dateOnly(DateTime.now()));
  }

  bool _canEdit(OfficeTask item) {
    if (_someoneElseFuture(item)) return false;
    if (widget.departments == null) return true;
    return _isSelf(item.employeeId) ||
        _onOwnTeam(item.employeeId) ||
        _byMe(item);
  }

  /// Own tasks, own team, or tasks this lead assigned — including reopen.
  bool _canToggle(OfficeTask item) {
    if (widget.departments == null) return true;
    return _isSelf(item.employeeId) ||
        _onOwnTeam(item.employeeId) ||
        _byMe(item);
  }

  Future<void> _openDetail(OfficeTask item) {
    final canEdit = _canEdit(item);
    final canToggle = _canToggle(item);
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (routeContext) => _TaskDetail(
          task: item,
          person: _name(item.employeeId),
          canEdit: canEdit,
          onEdit: () async {
            Navigator.of(routeContext).pop();
            await _edit(item);
          },
          onClose: canToggle
              ? () async {
                  Navigator.of(routeContext).pop();
                  await _close(item);
                }
              : null,
          onStatus: canToggle
              ? (status) async {
                  Navigator.of(routeContext).pop();
                  await _move(item, status);
                }
              : null,
        ),
      ),
    );
  }

  Future<void> _edit(OfficeTask item) async {
    if (!_canEdit(item)) return;
    final people = [
      ...(widget.departments == null ? _filteredPeople : _assignable),
    ];
    if (!people.any((person) => person.employeeId == item.employeeId)) {
      people.add(
        OfficePerson(
          employeeId: item.employeeId,
          name: _name(item.employeeId),
          blocked: false,
          deviceLocked: false,
        ),
      );
    }
    final saved = await showStudioSheet<bool>(
      context,
      builder: (context) => _AssignTask(people: people, editing: item),
    );
    if (saved == true) await _load();
  }

  Future<void> _openFilter() {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => _FilterMenu(
          people: _people,
          departments: _everyDepartmentName(_people),
          projects: _projectNames,
          tasks: _tasks,
          canEditOf: _canEdit,
          canToggleOf: _canToggle,
          onEdit: _edit,
          onToggle: _close,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (SessionScope.of(context).mockLocation) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.departments == null ? 'STUDIO' : 'TEAM',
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
    final ids = _ids;
    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 20, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${widget.departments == null ? 'STUDIO' : 'TEAM'}'
                          '  ·  ${weekdayShort(_day)} ${_day.day} ${monthShort(_day)}',
                          style: AlphaType.mark(
                            11,
                            color: AlphaColors.mist,
                            tracking: 2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text('Tasks', style: AlphaType.display(44)),
                      ],
                    ),
                  ),
                  TaskDaySwitcher(
                    day: _day,
                    onChanged: (day) => setState(() => _day = dateOnly(day)),
                  ),
                  IconButton(
                    tooltip: 'Copy tasks',
                    onPressed: () => _dailyTasks.currentState?.copyVisible(),
                    icon: const Icon(Icons.copy, color: AlphaColors.white),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                style: AlphaType.body(15),
                cursorColor: AlphaColors.white,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search by person or project',
                  hintStyle: AlphaType.body(14, color: AlphaColors.mute),
                  prefixIcon: const Icon(
                    Icons.search,
                    size: 20,
                    color: AlphaColors.mute,
                  ),
                  suffixIcon: _search.text.trim().isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () => setState(_search.clear),
                          icon: const Icon(
                            Icons.close,
                            size: 18,
                            color: AlphaColors.mute,
                          ),
                        ),
                  filled: true,
                  fillColor: const Color(0xFF111111),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 16,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: const BorderSide(color: AlphaColors.line),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: const BorderSide(color: AlphaColors.line),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: const BorderSide(color: AlphaColors.white),
                  ),
                ),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                color: AlphaColors.black,
                backgroundColor: AlphaColors.white,
                onRefresh: _load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 120),
                  children: [
                    ProjectDailyTasks(
                      key: _dailyTasks,
                      query: _search.text,
                      day: _day,
                    ),
                  ],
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
              onTap: _openComposer,
            ),
          ),
      ],
    );
  }
}

class _FilterMenu extends StatefulWidget {
  const _FilterMenu({
    required this.people,
    required this.departments,
    required this.projects,
    required this.tasks,
    required this.canEditOf,
    required this.canToggleOf,
    required this.onEdit,
    required this.onToggle,
  });

  final List<OfficePerson> people;
  final List<String> departments;
  final List<String> projects;
  final List<OfficeTask> tasks;
  final bool Function(OfficeTask item) canEditOf;
  final bool Function(OfficeTask item) canToggleOf;
  final Future<void> Function(OfficeTask item) onEdit;
  final Future<void> Function(OfficeTask item) onToggle;

  @override
  State<_FilterMenu> createState() => _FilterMenuState();
}

class _FilterMenuState extends State<_FilterMenu> {
  _TaskFilter? _picking;
  bool _people = false;
  _TaskFilter? _chosen;
  String? _personId;
  String? _department;
  String? _project;
  _Status _resultStatus = _Status.all;

  void _apply(
    _TaskFilter kind, {
    String? personId,
    String? department,
    String? project,
  }) {
    setState(() {
      _chosen = kind;
      _personId = personId;
      _department = department;
      _project = project;
      _people = false;
      _picking = null;
      _resultStatus = _Status.all;
    });
  }

  void _goBack() {
    if (_chosen != null) {
      setState(() => _chosen = null);
      return;
    }
    if (_people || _picking != null) {
      setState(() {
        _people = false;
        _picking = null;
      });
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AlphaColors.black,
      body: SafeArea(child: _chosen == null ? _picker() : _pinnedResults()),
    );
  }

  Widget _picker() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Back(onTap: _goBack),
              const SizedBox(height: 12),
              AlphaDisplayText(
                _resultTitle(),
                size: 40,
                textAlign: TextAlign.left,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
            children: [
              if (_people)
                _personList()
              else if (_picking == _TaskFilter.project)
                _projectList()
              else if (_picking != null)
                _teamList()
              else
                _menu(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _pinnedResults() {
    final session = SessionScope.of(context);
    final tasks = [
      for (final item in widget.tasks)
        if (_matches(item) && session.onDesk(item.task)) item,
    ];
    final open = tasks.where((item) => !item.task.done).length;
    final close = tasks.where((item) => item.task.done).length;
    final shown = switch (_resultStatus) {
      _Status.all => tasks,
      _Status.open => tasks.where((item) => !item.task.done).toList(),
      _Status.done => tasks.where((item) => item.task.done).toList(),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Back(onTap: _goBack),
              const SizedBox(height: 12),
              AlphaDisplayText(
                _resultTitle(),
                size: 40,
                textAlign: TextAlign.left,
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  _FilterChip(
                    label: 'All (${tasks.length})',
                    selected: _resultStatus == _Status.all,
                    onTap: () => setState(() => _resultStatus = _Status.all),
                  ),
                  const SizedBox(width: 8),
                  _FilterChip(
                    label: 'Open ($open)',
                    selected: _resultStatus == _Status.open,
                    onTap: () => setState(() => _resultStatus = _Status.open),
                  ),
                  const SizedBox(width: 8),
                  _FilterChip(
                    label: 'Close ($close)',
                    selected: _resultStatus == _Status.done,
                    onTap: () => setState(() => _resultStatus = _Status.done),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Expanded(child: _resultList(shown)),
      ],
    );
  }

  String _resultTitle() {
    if (_chosen == _TaskFilter.person) {
      for (final person in widget.people) {
        if (person.employeeId == _personId) return person.name;
      }
      return 'Person';
    }
    if (_chosen == _TaskFilter.team) return _department ?? 'Team';
    if (_chosen == _TaskFilter.project) return _project ?? 'Project';
    if (_people) return 'Which person?';
    if (_picking == _TaskFilter.project) return 'Which project?';
    if (_picking != null) return 'Which team?';
    return 'Filter';
  }

  bool _matches(OfficeTask item) {
    final chosen = _chosen;
    if (chosen == _TaskFilter.person) {
      return item.employeeId.trim().toUpperCase() ==
          (_personId?.trim().toUpperCase() ?? '');
    }
    if (chosen == _TaskFilter.team) {
      final department = _department?.trim().toLowerCase() ?? '';
      for (final person in widget.people) {
        if (person.employeeId.trim().toUpperCase() !=
            item.employeeId.trim().toUpperCase()) {
          continue;
        }
        return person.department.trim().toLowerCase() == department;
      }
      return false;
    }
    if (chosen == _TaskFilter.project) {
      return (item.task.project?.trim().toLowerCase() ?? '') ==
          (_project?.trim().toLowerCase() ?? '');
    }
    return false;
  }

  Widget _resultList(List<OfficeTask> shown) {
    shown.sort(
      (a, b) => a.task.assignee.toLowerCase().compareTo(
        b.task.assignee.toLowerCase(),
      ),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      children: [
        if (shown.isEmpty)
          Text(
            'Nothing in this filter.',
            style: AlphaType.body(14, color: AlphaColors.mute),
          )
        else
          for (final id in _peopleIn(shown))
            for (final mine in [
              [
                for (final item in shown)
                  if (item.employeeId.trim().toUpperCase() == id) item,
              ],
            ])
              _PersonTasks(
                name: _personName(id, shown),
                team: '',
                mocked: false,
                open: mine.where((item) => !item.task.done).length,
                done: mine.where((item) => item.task.done).length,
                tasks: [
                  for (final item in mine)
                    _TaskName(task: item.task, onTap: () => _openDetail(item)),
                ],
              ),
      ],
    );
  }

  List<String> _peopleIn(List<OfficeTask> tasks) {
    final ids = <String>[];
    for (final item in tasks) {
      final id = item.employeeId.trim().toUpperCase();
      if (id.isEmpty || ids.contains(id)) continue;
      ids.add(id);
    }
    ids.sort(
      (a, b) => _personName(
        a,
        tasks,
      ).toLowerCase().compareTo(_personName(b, tasks).toLowerCase()),
    );
    return ids;
  }

  String _personName(String employeeId, List<OfficeTask> tasks) {
    for (final person in widget.people) {
      if (person.employeeId.trim().toUpperCase() == employeeId) {
        return person.name;
      }
    }
    for (final item in tasks) {
      if (item.employeeId.trim().toUpperCase() != employeeId) continue;
      final name = item.task.assignee.trim();
      if (name.isNotEmpty) return name;
    }
    return employeeId;
  }

  void _openDetail(OfficeTask item) {
    final canEdit = widget.canEditOf(item);
    final canToggle = widget.canToggleOf(item);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (routeContext) => _TaskDetail(
          task: item,
          person: _personName(item.employeeId.trim().toUpperCase(), [item]),
          canEdit: canEdit,
          onEdit: () async {
            Navigator.of(routeContext).pop();
            Navigator.of(context).pop();
            await widget.onEdit(item);
          },
          onClose: canToggle
              ? () async {
                  Navigator.of(routeContext).pop();
                  Navigator.of(context).pop();
                  await widget.onToggle(item);
                }
              : null,
        ),
      ),
    );
  }

  Widget _menu() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Choice(
          title: 'Person',
          detail: 'One person',
          selected: false,
          onTap: () => setState(() => _people = true),
        ),
        _Choice(
          title: 'Team',
          detail: 'One team',
          selected: false,
          onTap: () => setState(() => _picking = _TaskFilter.team),
        ),
        _Choice(
          title: 'Project',
          detail: 'One project',
          selected: false,
          onTap: () => setState(() => _picking = _TaskFilter.project),
        ),
      ],
    );
  }

  Widget _personList() {
    if (widget.people.isEmpty) {
      return Text(
        'No one is on the list yet.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final person in widget.people)
          if (!AppConst.isAdmin(person.employeeId))
            _Choice(
              title: person.name,
              detail: person.department.isEmpty
                  ? person.employeeId
                  : person.department,
              selected: false,
              onTap: () =>
                  _apply(_TaskFilter.person, personId: person.employeeId),
            ),
      ],
    );
  }

  Widget _projectList() {
    if (widget.projects.isEmpty) {
      return Text(
        'No projects are set yet.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final name in widget.projects)
          _Choice(
            title: name,
            selected: false,
            onTap: () => _apply(_TaskFilter.project, project: name),
          ),
      ],
    );
  }

  Widget _teamList() {
    final kind = _picking ?? _TaskFilter.team;
    if (widget.departments.isEmpty) {
      return Text(
        'No teams are set yet.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final name in widget.departments)
          _Choice(
            title: name,
            selected: false,
            onTap: () => _apply(kind, department: name),
          ),
      ],
    );
  }
}

class _AdminStatusFilters extends StatelessWidget {
  const _AdminStatusFilters({
    required this.all,
    required this.open,
    required this.done,
    required this.status,
    required this.onAll,
    required this.onOpen,
    required this.onDone,
  });

  final int all;
  final int open;
  final int done;
  final _Status status;
  final VoidCallback onAll;
  final VoidCallback onOpen;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          _FilterChip(
            label: 'All',
            count: all,
            selected: status == _Status.all,
            onTap: onAll,
          ),
          const SizedBox(width: 8),
          _FilterChip(
            label: 'Open',
            count: open,
            selected: status == _Status.open,
            onTap: onOpen,
          ),
          const SizedBox(width: 8),
          _FilterChip(
            label: 'Done',
            count: done,
            selected: status == _Status.done,
            onTap: onDone,
          ),
        ],
      ),
    );
  }
}

class _LeadChipRow extends StatelessWidget {
  const _LeadChipRow({
    required this.chip,
    required this.all,
    required this.personal,
    required this.team,
    required this.given,
    required this.open,
    required this.close,
    required this.onSelected,
  });

  final _LeadChip chip;
  final int all;
  final int personal;
  final int team;
  final int given;
  final int open;
  final int close;
  final ValueChanged<_LeadChip> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          _FilterChip(
            label: 'All',
            count: all,
            selected: chip == _LeadChip.all,
            onTap: () => onSelected(_LeadChip.all),
          ),
          const SizedBox(width: 8),
          _FilterChip(
            label: 'Personal',
            count: personal,
            selected: chip == _LeadChip.personal,
            onTap: () => onSelected(_LeadChip.personal),
          ),
          const SizedBox(width: 8),
          _FilterChip(
            label: 'Team',
            count: team,
            selected: chip == _LeadChip.team,
            onTap: () => onSelected(_LeadChip.team),
          ),
          const SizedBox(width: 8),
          if (given > 0) ...[
            _FilterChip(
              label: 'Assigned by me',
              count: given,
              selected: chip == _LeadChip.given,
              onTap: () => onSelected(_LeadChip.given),
            ),
            const SizedBox(width: 8),
          ],
          _FilterChip(
            label: 'Open',
            count: open,
            selected: chip == _LeadChip.open,
            onTap: () => onSelected(_LeadChip.open),
          ),
          const SizedBox(width: 8),
          _FilterChip(
            label: 'Close',
            count: close,
            selected: chip == _LeadChip.close,
            onTap: () => onSelected(_LeadChip.close),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AlphaMotion.press,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AlphaColors.white : AlphaColors.panel,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AlphaColors.white : AlphaColors.line,
          ),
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
            if (count != null) ...[
              const SizedBox(width: 6),
              Text(
                '$count',
                style: AlphaType.figures(12, color: AlphaColors.mute),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyList extends StatelessWidget {
  const _EmptyList({required this.filtered});

  final bool filtered;

  @override
  Widget build(BuildContext context) {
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
            child: Icon(
              filtered ? Icons.filter_alt_off_outlined : Icons.inbox_outlined,
              color: AlphaColors.mist,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            filtered ? 'Nothing here.' : 'No tasks yet.',
            style: AlphaType.display(26),
          ),
          const SizedBox(height: 6),
          Text(
            filtered
                ? 'Try another filter.'
                : 'Tap + to give someone their first task.',
            textAlign: TextAlign.center,
            style: AlphaType.body(13, color: AlphaColors.mute),
          ),
        ],
      ),
    );
  }
}

class _PersonTasks extends StatelessWidget {
  const _PersonTasks({
    required this.name,
    required this.team,
    required this.mocked,
    required this.open,
    required this.done,
    required this.tasks,
  });

  final String name;
  final String team;
  final bool mocked;
  final int open;
  final int done;
  final List<Widget> tasks;

  @override
  Widget build(BuildContext context) {
    final total = open + done;
    final share = total == 0 ? 0.0 : done / total;
    final accent = mocked ? AlphaColors.warning : AlphaColors.white;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: mocked
              ? AlphaColors.warning.withValues(alpha: 0.6)
              : AlphaColors.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 16, 12),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AlphaColors.ink,
                    border: Border.all(color: AlphaColors.line),
                  ),
                  child: Text(
                    initialsOf(name),
                    style: AlphaType.mark(12, tracking: 0.6, color: accent),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AlphaType.body(
                                16,
                                weight: FontWeight.w700,
                                color: accent,
                              ),
                            ),
                          ),
                          if (mocked) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: AlphaColors.warning),
                              ),
                              child: Text(
                                'MOCK',
                                style: AlphaType.mark(
                                  9,
                                  color: AlphaColors.warning,
                                  tracking: 1.2,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (team.isNotEmpty) team,
                          '$open open',
                          '$done done',
                        ].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(12, color: AlphaColors.mute),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 30,
                  height: 30,
                  child: CircularProgressIndicator(
                    value: share,
                    strokeWidth: 3,
                    color: AlphaColors.white,
                    backgroundColor: AlphaColors.ghost,
                    strokeCap: StrokeCap.round,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AlphaColors.line),
          for (var index = 0; index < tasks.length; index++) ...[
            if (index > 0)
              const Divider(height: 1, indent: 48, color: AlphaColors.line),
            tasks[index],
          ],
        ],
      ),
    );
  }
}

/// Short pill text for who assigned [task], e.g. `BY YOU` or `BY PRAJAL`.
String? _assignerPill(WorkTask task, {required bool byYou}) {
  if (byYou) return 'BY YOU';
  final raw = task.assignedBy?.trim() ?? '';
  if (raw.isEmpty) return null;
  final value = raw.toLowerCase();
  if (value == 'admin') return 'BY ADMIN';
  if (value == 'team lead') return 'BY TEAM LEAD';
  final first = raw.split(RegExp(r'\s+')).first;
  if (first.isEmpty) return null;
  return 'BY ${first.toUpperCase()}';
}

class _TaskName extends StatelessWidget {
  const _TaskName({required this.task, required this.onTap});

  final WorkTask task;
  final VoidCallback onTap;

  final bool byYou = false;
  final bool showAssigner = false;

  @override
  Widget build(BuildContext context) {
    final done = task.done;
    final project = task.project?.trim() ?? '';
    final meta = [
      priorityLabel(task.priority),
      if (project.isNotEmpty) project,
      if (task.onDate != null) formatDay(task.onDate!),
      if (task.comments.isNotEmpty)
        task.comments.length == 1 ? '1 note' : '${task.comments.length} notes',
    ];
    final dot = switch (task.priority) {
      TaskPriority.high => AlphaColors.warning,
      TaskPriority.normal => AlphaColors.mist,
      TaskPriority.low => AlphaColors.ghost,
    };
    final pill = (showAssigner || byYou)
        ? _assignerPill(task, byYou: byYou)
        : null;
    final highlight = byYou && !done;
    return Material(
      color: highlight ? AlphaColors.ink : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
          child: Row(
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? AlphaColors.white : Colors.transparent,
                  border: Border.all(
                    color: done ? AlphaColors.white : AlphaColors.ghost,
                    width: 1.5,
                  ),
                ),
                child: done
                    ? const Icon(
                        Icons.check,
                        size: 13,
                        color: AlphaColors.black,
                      )
                    : null,
              ),
              const SizedBox(width: 12),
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
                            weight: FontWeight.w600,
                            color: done ? AlphaColors.mute : AlphaColors.white,
                          ).copyWith(
                            decoration: done
                                ? TextDecoration.lineThrough
                                : TextDecoration.none,
                            decorationColor: AlphaColors.mute,
                          ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: dot,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            meta.join('  ·  '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AlphaType.body(12, color: AlphaColors.mute),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (pill != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: byYou && !done
                        ? AlphaColors.white
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: byYou && !done
                          ? AlphaColors.white
                          : done
                          ? AlphaColors.line
                          : AlphaColors.mist,
                    ),
                  ),
                  child: Text(
                    pill,
                    style: AlphaType.mark(
                      9,
                      tracking: 1.1,
                      color: byYou && !done
                          ? AlphaColors.black
                          : done
                          ? AlphaColors.mute
                          : AlphaColors.mist,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 4),
              const Icon(
                Icons.chevron_right,
                size: 18,
                color: AlphaColors.ghost,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TaskDetail extends StatelessWidget {
  const _TaskDetail({
    required this.task,
    required this.person,
    required this.canEdit,
    required this.onEdit,
    this.onClose,
    this.onStatus,
  });

  final OfficeTask task;
  final String person;
  final bool canEdit;
  final Future<void> Function() onEdit;
  final Future<void> Function()? onClose;
  final Future<void> Function(TaskStatus status)? onStatus;

  @override
  Widget build(BuildContext context) {
    final item = task.task;
    final created = item.createdOn;
    final when = created == null
        ? item.timeLabel
        : '${formatDay(created)}  ${formatHm(created)}';
    final assigned = assignedByLine(item.assignedBy);
    final project = item.project?.trim() ?? '';
    final reason = item.pendingReason?.trim() ?? '';
    final lines = <Widget>[
      _DetailLine(icon: Icons.person_outline, label: 'Person', value: person),
      if (assigned != null)
        _DetailLine(
          icon: Icons.outbox_outlined,
          label: 'Assigned by',
          value: assigned.replaceFirst('Assigned by ', ''),
        ),
      if (project.isNotEmpty)
        _DetailLine(
          icon: Icons.folder_outlined,
          label: 'Project',
          value: project,
        ),
      if (item.onDate != null)
        _DetailLine(
          icon: Icons.event_outlined,
          label: 'Planned for',
          value: formatDay(item.onDate!),
        ),
      if (when.trim().isNotEmpty)
        _DetailLine(icon: Icons.add_task, label: 'Created', value: when),
      if (item.timeLabel.trim().isNotEmpty && created != null)
        _DetailLine(icon: Icons.schedule, label: 'Time', value: item.timeLabel),
    ];
    final dot = switch (item.priority) {
      TaskPriority.high => AlphaColors.warning,
      TaskPriority.normal => AlphaColors.mist,
      TaskPriority.low => AlphaColors.ghost,
    };
    return Scaffold(
      backgroundColor: AlphaColors.black,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: _Back(onTap: () => Navigator.of(context).pop()),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: item.done
                            ? Colors.transparent
                            : AlphaColors.white,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: item.done
                              ? AlphaColors.line
                              : AlphaColors.white,
                        ),
                      ),
                      child: Text(
                        taskStatusLabel(item.boardStatus).toUpperCase(),
                        style: AlphaType.mark(
                          10,
                          tracking: 1.4,
                          color: item.done
                              ? AlphaColors.mist
                              : AlphaColors.black,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: dot,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${priorityLabel(item.priority)} priority',
                      style: AlphaType.body(13, color: AlphaColors.mist),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                AlphaDisplayText(item.title, size: 34),
                if (reason.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AlphaColors.ink,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AlphaColors.warning.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.info_outline,
                          size: 16,
                          color: AlphaColors.warning,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Left open: $reason',
                            style: AlphaType.body(14, height: 1.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Container(
                  decoration: BoxDecoration(
                    color: AlphaColors.panel,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AlphaColors.line),
                  ),
                  child: Column(
                    children: [
                      for (var index = 0; index < lines.length; index++) ...[
                        if (index > 0)
                          const Divider(
                            height: 1,
                            indent: 48,
                            color: AlphaColors.line,
                          ),
                        lines[index],
                      ],
                    ],
                  ),
                ),
                if (onStatus != null) ...[
                  const SizedBox(height: 22),
                  TaskStatusPicker(
                    status: item.boardStatus,
                    onSelected: (status) {
                      if (status == item.boardStatus) return;
                      onStatus!(status);
                    },
                  ),
                ],
                if (canEdit || onClose != null) ...[
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      if (onClose != null)
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AlphaColors.white,
                              side: const BorderSide(color: AlphaColors.line),
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            onPressed: onClose,
                            child: Text(
                              item.done ? 'Reopen' : 'Mark done',
                              style: AlphaType.body(
                                15,
                                weight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      if (canEdit && onClose != null) const SizedBox(width: 10),
                      if (canEdit)
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: AlphaColors.white,
                              foregroundColor: AlphaColors.black,
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            onPressed: onEdit,
                            child: Text(
                              'Edit',
                              style: AlphaType.body(
                                15,
                                weight: FontWeight.w700,
                                color: AlphaColors.black,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 24),
                TaskNotes(comments: item.comments),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AlphaColors.mute),
          const SizedBox(width: 14),
          Text(label, style: AlphaType.body(14, color: AlphaColors.mute)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: AlphaType.body(14, weight: FontWeight.w700),
            ),
          ),
        ],
      ),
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

class _AssignTask extends StatefulWidget {
  const _AssignTask({
    required this.people,
    this.departments = const [],
    this.editing,
    this.self,
    this.assigner,
    this.initialProject,
  });

  /// Project selected before the task form opens.
  final String? initialProject;

  final List<OfficePerson> people;
  final List<String> departments;
  final OfficeTask? editing;

  /// Set for a team lead, so a new task can be for them or their team.
  final OfficePerson? self;

  /// Set for a client servicing member. Their name is saved as who assigned it.
  final OfficePerson? assigner;

  @override
  State<_AssignTask> createState() => _AssignTaskState();
}

class _AssignTaskState extends State<_AssignTask> {
  final _title = TextEditingController();
  String? _employeeId;
  String? _teamName;
  bool? _forTeam;
  int _step = 0;
  TaskPriority _priority = TaskPriority.normal;
  String? _project;
  DateTime _day = dateOnly(DateTime.now());
  String? _estimate;
  bool _custom = false;
  Duration? _customDuration;
  String? _kept;
  bool _saving = false;
  String? _error;

  static const _estimates = [
    '15 min',
    '30 min',
    '1 hour',
    '2 hours',
    '4 hours',
    '1 day',
  ];

  bool get _asksDuration => widget.self != null;

  List<String> get _steps => [
    'Who',
    'Task',
    if (_asksDuration) 'About',
    'Priority',
  ];

  @override
  void initState() {
    super.initState();
    final editing = widget.editing;
    if (editing != null) {
      _employeeId = editing.employeeId;
      _title.text = editing.task.title;
      _priority = editing.task.priority;
      _project = editing.task.project;
      _day = _keptDay(editing.task.onDate);
      _readAbout(editing.task.timeLabel);
      _step = 1;
    } else {
      _project = widget.initialProject;
      if (widget.self == null) _forTeam = false;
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

  DateTime? get _scheduledDay => _later ? _day : null;

  DateTime _keptDay(DateTime? planned) {
    final today = dateOnly(DateTime.now());
    if (planned == null) return today;
    final day = dateOnly(planned);
    return day.isBefore(today) ? today : day;
  }

  Future<void> _pickDay() async {
    final today = dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      helpText: 'TASK DATE',
      builder: (context, child) {
        return Theme(
          data: ThemeData.dark().copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AlphaColors.white,
              onPrimary: AlphaColors.black,
              surface: AlphaColors.ink,
              onSurface: AlphaColors.white,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
    if (!mounted || picked == null) return;
    setState(() => _day = dateOnly(picked));
  }

  String? get _namedProject {
    final name = _project?.trim() ?? '';
    return name.isEmpty ? null : name;
  }

  List<String> get _projectOptions {
    final names = <String>[...AppConst.allProjects];
    final current = _namedProject;
    if (current != null &&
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

  String get _savedAbout {
    if (!_asksDuration) return widget.editing?.task.timeLabel ?? '';
    return _aboutLabel;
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

  OfficePerson? get _person {
    for (final person in widget.people) {
      if (person.employeeId == _employeeId) return person;
    }
    final self = widget.self;
    if (self != null && self.employeeId == _employeeId) return self;
    return null;
  }

  void _go(int step) => setState(() {
    _step = step;
    _error = null;
  });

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

  String? _assignerName() {
    final assigner = widget.assigner;
    if (assigner != null) return assigner.name;
    if (widget.self == null) return 'admin';
    return 'team lead';
  }

  bool _isSelfPerson(OfficePerson person) {
    final self = widget.self ?? widget.assigner;
    if (self == null) return false;
    return person.employeeId.trim().toUpperCase() ==
        self.employeeId.trim().toUpperCase();
  }

  String? _assignedByFor(OfficePerson person) {
    if (_isSelfPerson(person)) return null;
    return _assignerName();
  }

  List<OfficePerson> get _assignPeople {
    final me =
        SessionScope.of(context).account?.employeeId.trim().toUpperCase() ?? '';
    return [
      for (final person in widget.people)
        if (!AppConst.isAdmin(person.employeeId) &&
            person.employeeId.trim().toUpperCase() != me)
          person,
    ];
  }

  List<OfficePerson> _members(String team) {
    final key = team.trim().toLowerCase();
    return [
      for (final person in _assignPeople)
        if (person.department.trim().toLowerCase() == key) person,
    ];
  }

  void _logSaved({
    required String title,
    required List<(OfficePerson, String)> saved,
    required String? team,
    required bool edited,
  }) {
    final account = SessionScope.of(context).account;
    if (account == null) return;
    final me = account.name.trim().isEmpty
        ? account.employeeId
        : account.name.trim();
    final myId = account.employeeId.trim().toUpperCase();
    String nameOf(String id) {
      for (final person in widget.people) {
        if (person.employeeId.trim().toUpperCase() == id) return person.name;
      }
      return '';
    }

    unawaited(
      ActivityLog.recordAll([
        if (!edited)
          for (final (person, taskId) in saved)
            for (final lead in [ActivityLog.leadOf(person.department)])
              if (lead.isNotEmpty &&
                  lead != myId &&
                  person.employeeId.trim().toUpperCase() != myId &&
                  lead != person.employeeId.trim().toUpperCase())
                ActivityEntry(
                  kind: ActivityKind.taskAssigned,
                  text:
                      '$me assigned "$title" to ${person.name} on your ${person.department} team.',
                  actorId: account.employeeId,
                  actorName: me,
                  targetId: lead,
                  targetName: nameOf(lead),
                  ref: taskId,
                  ownerId: person.employeeId,
                  ownerName: person.name,
                ),
        for (final (person, taskId) in saved)
          ActivityEntry(
            kind: edited || person.employeeId.trim().toUpperCase() == myId
                ? ActivityKind.taskAdded
                : ActivityKind.taskAssigned,
            text: edited
                ? '$me updated "$title" for ${person.name}.'
                : person.employeeId.trim().toUpperCase() == myId
                ? '$me added "$title".'
                : team != null
                ? '$me assigned "$title" to ${person.name} ($team team).'
                : '$me assigned "$title" to ${person.name}.',
            actorId: account.employeeId,
            actorName: me,
            targetId: person.employeeId,
            targetName: person.name,
            ref: taskId,
          ),
      ]),
    );
  }

  Future<void> _save() async {
    final person = _person;
    final team = _teamName;
    final title = _title.text.trim();
    final members = team == null ? const <OfficePerson>[] : _members(team);
    if (title.isEmpty || _saving) return;
    if (team == null && person == null) return;
    if (team != null && members.isEmpty) return;
    if (widget.editing != null && person == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final editing = widget.editing;
    final current = person;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final saved = editing != null && current != null
        ? await TaskDirectory.updateFor(
            employeeId: current.employeeId,
            previousEmployeeId: editing.employeeId,
            task: editing.task.copyWith(
              title: title,
              assignee: current.name,
              timeLabel: _savedAbout,
              priority: _priority,
              today: _scheduledDay == null,
              project: _namedProject,
              clearProject: _namedProject == null,
              onDate: _scheduledDay,
              clearOnDate: _scheduledDay == null,
              clearAssignedBy:
                  _isSelfPerson(current) &&
                  (editing.task.assignedBy?.trim().toLowerCase() ==
                      'team lead'),
            ),
          )
        : team != null
        ? await TaskDirectory.addForTeam(
            people: members,
            title: title,
            timeLabel: _savedAbout,
            priority: _priority,
            assignedBy: _assignerName(),
            assignedById: SessionScope.of(context).account?.employeeId,
            project: _namedProject,
            onDate: _scheduledDay,
            withoutAssignedById:
                widget.self?.employeeId ?? widget.assigner?.employeeId,
            stamp: stamp,
          )
        : await TaskDirectory.addFor(
            stamp: stamp,
            employeeId: person!.employeeId,
            assignee: person.name,
            title: title,
            timeLabel: _savedAbout,
            priority: _priority,
            assignedBy: _assignedByFor(person),
            assignedById: SessionScope.of(context).account?.employeeId,
            project: _namedProject,
            onDate: _scheduledDay,
          );
    if (!mounted) return;
    if (saved) {
      final teamMembers = TaskDirectory.teamMembers(members);
      _logSaved(
        title: title,
        saved: editing != null
            ? [(person!, editing.task.id)]
            : team == null
            ? [(person!, TaskDirectory.taskIdFor(stamp))]
            : [
                for (var index = 0; index < teamMembers.length; index++)
                  (
                    teamMembers[index],
                    TaskDirectory.teamTaskIdFor(stamp, index),
                  ),
              ],
        team: editing == null ? team : null,
        edited: editing != null,
      );
    }
    if (!saved) {
      setState(() {
        _saving = false;
        _error = 'The task was not saved.';
      });
      return;
    }
    if (_later) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AlphaColors.ink,
          content: Text(
            'This task will show on ${formatDay(_day)}.',
            style: AlphaType.body(14),
          ),
        ),
      );
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final person = _person;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Row(
            children: [
              if (_step > 0)
                _Back(
                  onTap: () {
                    if (_step == 1 &&
                        widget.self != null &&
                        widget.editing == null) {
                      setState(() {
                        _step = 0;
                        _forTeam = null;
                        _employeeId = null;
                        _teamName = null;
                        _error = null;
                      });
                      return;
                    }
                    _go(_step - 1);
                  },
                )
              else if (widget.self != null &&
                  _forTeam != null &&
                  widget.editing == null)
                _Back(
                  onTap: () => setState(() {
                    _forTeam = null;
                    _employeeId = null;
                    _teamName = null;
                    _error = null;
                  }),
                )
              else
                const SizedBox(width: 36),
              const Spacer(),
              Text(
                '${_step + 1}  /  ${_steps.length}',
                style: AlphaType.figures(14, color: AlphaColors.mist),
              ),
              const SizedBox(width: 12),
              _Back(
                icon: Icons.close,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _steps[_step].toUpperCase(),
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
          ),
          const SizedBox(height: 4),
          AlphaDisplayText(_headline(person), size: 40),
          const SizedBox(height: 18),
          switch (_step) {
            0 => _who(),
            1 => _task(),
            2 => _asksDuration ? _about() : _urgency(),
            _ => _urgency(),
          },
        ],
      ),
    );
  }

  String _headline(OfficePerson? person) {
    return switch (_step) {
      0 =>
        _forTeam == null && widget.editing == null
            ? widget.self == null
                  ? 'Person or team?'
                  : 'Who is this for?'
            : _forTeam == true && widget.self != null
            ? 'Which person?'
            : _forTeam == true
            ? 'Which team?'
            : 'Which person?',
      1 => _teamName ?? person?.name ?? 'The task',
      2 => _asksDuration ? 'How long?' : 'How urgent?',
      _ => 'How urgent?',
    };
  }

  Widget _who() {
    if (widget.editing == null && _forTeam == null) {
      final self = widget.self;
      if (self != null) return _meOrMember(self);
      return Column(
        children: [
          _Choice(
            title: 'A person',
            detail: 'One person',
            selected: false,
            onTap: () => setState(() => _forTeam = false),
          ),
          _Choice(
            title: 'A team',
            detail: 'Everyone on that team',
            selected: false,
            onTap: () => setState(() => _forTeam = true),
          ),
        ],
      );
    }
    if (_forTeam == true) {
      if (widget.self != null) return _oneMember();
      return _teams();
    }
    final people = _assignPeople;
    if (people.isEmpty) {
      return Text(
        'No one is on the list yet.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    return Column(
      children: [
        for (final person in people)
          _Choice(
            title: person.name,
            detail: person.employeeId,
            selected: person.employeeId == _employeeId,
            onTap: () {
              setState(() {
                _employeeId = person.employeeId;
                _teamName = null;
              });
              _go(1);
            },
          ),
      ],
    );
  }

  Widget _meOrMember(OfficePerson self) {
    return Column(
      children: [
        _Choice(
          title: 'Me',
          detail: self.name,
          selected: false,
          onTap: () {
            setState(() {
              _forTeam = false;
              _employeeId = self.employeeId;
              _teamName = null;
              _error = null;
            });
            _go(1);
          },
        ),
        _Choice(
          title: 'A team member',
          detail: 'Anyone in the studio',
          selected: false,
          onTap: () => setState(() {
            _forTeam = true;
            _employeeId = null;
            _teamName = null;
            _error = null;
          }),
        ),
      ],
    );
  }

  Widget _oneMember() {
    final selfId = widget.self?.employeeId.trim().toUpperCase() ?? '';
    final people = [
      for (final person in _assignPeople)
        if (person.employeeId.trim().toUpperCase() != selfId) person,
    ];
    if (people.isEmpty) {
      return Text(
        'No one else is on this team yet.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    return Column(
      children: [
        for (final person in people)
          _Choice(
            title: person.name,
            detail: person.department.isEmpty
                ? person.employeeId
                : person.department,
            selected: person.employeeId == _employeeId,
            onTap: () {
              setState(() {
                _employeeId = person.employeeId;
                _teamName = null;
              });
              _go(1);
            },
          ),
      ],
    );
  }

  Widget _teams() {
    if (widget.departments.isEmpty) {
      return Text(
        'No teams are set yet.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    return Column(
      children: [
        for (final name in widget.departments)
          _Choice(
            title: name,
            detail: '${_members(name).length} people',
            selected: _teamName == name,
            onTap: () {
              if (_members(name).isEmpty) {
                setState(() => _error = 'No one is on this team yet.');
                return;
              }
              setState(() {
                _teamName = name;
                _employeeId = null;
                _error = null;
              });
              _go(1);
            },
          ),
        if (_error != null) ...[
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _error!,
              style: AlphaType.body(13, color: AlphaColors.warning),
            ),
          ),
        ],
      ],
    );
  }

  Widget _task() {
    final ready = _title.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _title,
          autofocus: true,
          minLines: 3,
          maxLines: 4,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          textCapitalization: TextCapitalization.sentences,
          textAlignVertical: TextAlignVertical.top,
          style: AlphaType.body(18),
          decoration: const InputDecoration(hintText: 'What needs doing?'),
        ),
        const SizedBox(height: 16),
        Text(
          'DATE',
          style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
        ),
        const SizedBox(height: 8),
        _Choice(
          title: _later ? formatDay(_day) : 'Today',
          detail: _later ? 'Shows on this day' : 'Shows today',
          selected: true,
          onTap: _pickDay,
        ),
        if (_projectOptions.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'PROJECT',
            style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _TimeChip(
                label: 'None',
                selected: _project == null || _project!.trim().isEmpty,
                onTap: () => setState(() => _project = null),
              ),
              for (final name in _projectOptions)
                _TimeChip(
                  label: name,
                  selected: _project?.toLowerCase() == name.toLowerCase(),
                  onTap: () => setState(() => _project = name),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        _Next(
          label: _asksDuration ? 'NEXT' : 'PRIORITY',
          enabled: ready,
          onTap: () => _go(2),
        ),
      ],
    );
  }

  Widget _about() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'OPTIONAL',
          style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final estimate in _estimates) ...[
                _TimeChip(
                  label: estimate,
                  selected: !_custom && _estimate == estimate,
                  onTap: () => setState(() {
                    _custom = false;
                    _estimate = estimate;
                  }),
                ),
                const SizedBox(width: 8),
              ],
              _TimeChip(
                label: _customChip,
                selected: _custom,
                onTap: _pickCustom,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _Next(label: 'NEXT', enabled: true, onTap: () => _go(3)),
      ],
    );
  }

  Widget _urgency() {
    return Column(
      children: [
        for (final priority in TaskPriority.values)
          _Choice(
            title: priorityLabel(priority),
            selected: _priority == priority,
            onTap: () => setState(() => _priority = priority),
          ),
        if (_error != null) ...[
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _error!,
              style: AlphaType.body(13, color: AlphaColors.warning),
            ),
          ),
        ],
        const SizedBox(height: 8),
        _Next(
          label: _saving
              ? 'SAVING'
              : widget.editing == null
              ? 'ADD'
              : 'SAVE',
          enabled: !_saving,
          onTap: _save,
        ),
      ],
    );
  }
}

class _Back extends StatelessWidget {
  const _Back({required this.onTap, this.icon = Icons.arrow_back});

  final VoidCallback onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(side: BorderSide(color: AlphaColors.line)),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 36,
          height: 36,
          child: Icon(icon, size: 18, color: AlphaColors.white),
        ),
      ),
    );
  }
}

class _TimeChip extends StatelessWidget {
  const _TimeChip({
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
            14,
            color: selected ? AlphaColors.black : AlphaColors.white,
            weight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.title,
    required this.selected,
    required this.onTap,
    this.detail,
  });

  final String title;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? AlphaColors.white : AlphaColors.black,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected ? AlphaColors.white : AlphaColors.line,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AlphaType.body(
                    16,
                    weight: FontWeight.w700,
                    color: selected ? AlphaColors.black : AlphaColors.white,
                  ),
                ),
                if (detail != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail!,
                    style: AlphaType.body(
                      12,
                      color: selected ? AlphaColors.ink : AlphaColors.mute,
                    ),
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

class _Next extends StatelessWidget {
  const _Next({
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: enabled ? AlphaColors.white : AlphaColors.ghost,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: AlphaType.mark(
                12,
                color: enabled ? AlphaColors.black : AlphaColors.mute,
                tracking: 1.6,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
