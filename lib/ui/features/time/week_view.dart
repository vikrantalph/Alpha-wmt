import 'package:material_ui/material_ui.dart';

import '../../../data/firestore/office_directory.dart';
import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../core/widgets/sheets.dart';
import '../tasks/tasks_view.dart';
import 'project_calendar_tasks.dart';

class WeekView extends StatefulWidget {
  const WeekView({super.key});

  @override
  State<WeekView> createState() => _WeekViewState();
}

enum _CalendarPane { punch, task, team }

class _WeekViewState extends State<WeekView> with ReloadOnRefresh {
  late DateTime _month;
  late DateTime _selected;
  _CalendarPane _pane = _CalendarPane.punch;
  List<OfficeTask> _office = const [];
  bool _officeRequested = false;
  List<PunchMark> _marks = const [];
  Set<DateTime> _projectDays = const {};
  Set<DateTime> _teamProjectDays = const {};

  void _setProjectDays(Set<DateTime> days, {required bool team}) {
    if (!mounted) return;
    final current = team ? _teamProjectDays : _projectDays;
    if (current.length == days.length && current.containsAll(days)) return;
    setState(() {
      if (team) {
        _teamProjectDays = days;
      } else {
        _projectDays = days;
      }
    });
  }

  @override
  void initState() {
    super.initState();
    final today = dateOnly(DateTime.now());
    _month = DateTime(today.year, today.month);
    _selected = today;
    _loadPunches();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final session = SessionScope.of(context);
      session.reloadTasks();
    });
  }

  @override
  Future<void> reloadView() async {
    await _loadPunches();
    if (_officeRequested) await _loadOffice();
    if (!mounted) return;
    await SessionScope.of(context).reloadTasks();
  }

  Future<void> _loadPunches() async {
    final month = DateTime(_month.year, _month.month);
    final marks = await OfficeDirectory.punches(
      month,
      DateTime(month.year, month.month + 1),
    );
    if (!mounted) return;
    if (_month.year != month.year || _month.month != month.month) return;
    if (marks == null) return;
    setState(() => _marks = marks);
  }

  void _ensureOffice(bool lead) {
    if (!lead || _officeRequested) return;
    _officeRequested = true;
    _loadOffice();
  }

  Future<void> _loadOffice() async {
    final tasks = await OfficeDirectory.tasks();
    if (!mounted) return;
    setState(() => _office = tasks ?? const []);
  }

  bool _taskOn(WorkTask task, DateTime day) {
    final today = dateOnly(DateTime.now());
    final planned = task.onDate;
    if (planned != null) return isSameDay(planned, day);
    if (task.today && !task.done) return isSameDay(day, today);
    final created = task.createdOn;
    if (created != null) return isSameDay(created, day);
    return task.today && isSameDay(day, today);
  }

  List<OfficeTask> _officeOn(DateTime day) {
    final rows = [
      for (final item in _office)
        if (_taskOn(item.task, day)) item,
    ];
    rows.sort((a, b) {
      final byName = a.task.assignee.toLowerCase().compareTo(
        b.task.assignee.toLowerCase(),
      );
      if (byName != 0) return byName;
      return a.task.title.toLowerCase().compareTo(b.task.title.toLowerCase());
    });
    return rows;
  }

  void _shiftMonth(int delta) {
    final next = DateTime(_month.year, _month.month + delta);
    final today = dateOnly(DateTime.now());
    setState(() {
      _month = next;
      if (_selected.year == next.year && _selected.month == next.month) return;
      if (today.year == next.year && today.month == next.month) {
        _selected = today;
        return;
      }
      _selected = next;
    });
    _loadPunches();
  }

  List<Shift> _shiftsFor(DateTime day) {
    final session = SessionScope.of(context);
    final local = session.shiftsOn(day);
    final id = session.account?.employeeId.trim().toUpperCase() ?? '';
    if (id.isEmpty) return local;
    final mine = [
      for (final mark in _marks)
        if (mark.employeeId.trim().toUpperCase() == id &&
            isSameDay(mark.at, day))
          mark,
    ];
    if (mine.isEmpty) return local;
    return _mergeShifts(OfficeDirectory.pairShifts(mine), local);
  }

  List<Shift> _mergeShifts(List<Shift> remote, List<Shift> local) {
    final remoteOpen = remote.any((shift) => shift.end == null);
    final extra = <Shift>[];
    for (final shift in local) {
      if (shift.end == null && remoteOpen) continue;
      final matched = remote.any(
        (item) => item.start.difference(shift.start).inMinutes.abs() <= 2,
      );
      if (!matched) extra.add(shift);
    }
    return [...remote, ...extra]..sort((a, b) => a.start.compareTo(b.start));
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final today = dateOnly(session.now);
    final selected = dateOnly(_selected);
    final future = selected.isAfter(today);
    final lead = session.isCare && !session.isAdmin;
    _ensureOffice(lead);
    final teamOn = lead && _pane == _CalendarPane.team;
    final punchOn = !future && !teamOn && _pane == _CalendarPane.punch;
    final shifts = _shiftsFor(_selected);
    final worked = _worked(shifts, session.now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'CALENDAR',
                style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  _MonthButton(
                    icon: Icons.chevron_left,
                    onTap: () => _shiftMonth(-1),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          monthShort(DateTime(_month.year, _month.month)),
                          style: AlphaType.mark(12, tracking: 2),
                        ),
                        Text('${_month.year}', style: AlphaType.figures(28)),
                      ],
                    ),
                  ),
                  _MonthButton(
                    icon: Icons.chevron_right,
                    onTap: () => _shiftMonth(1),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
            children: [
              _MonthGrid(
                month: _month,
                today: today,
                selected: _selected,
                hasPunch: (day) => _shiftsFor(day).isNotEmpty,
                hasTask: (day) =>
                    _projectDays.contains(dateOnly(day)) ||
                    (lead && _teamProjectDays.contains(dateOnly(day))),
                missed: (day) =>
                    _shiftsFor(day).any((shift) => shift.missedOut),
                onSelect: (day) => setState(() => _selected = dateOnly(day)),
              ),
              const SizedBox(height: 20),
              _PaneTabs(
                showPunch: !future,
                showTeam: lead,
                punch: punchOn,
                team: teamOn,
                onPunch: () => setState(() => _pane = _CalendarPane.punch),
                onTask: () => setState(() => _pane = _CalendarPane.task),
                onTeam: () => setState(() => _pane = _CalendarPane.team),
              ),
              const SizedBox(height: 16),
              if (lead)
                Offstage(
                  offstage: true,
                  child: ProjectCalendarTasks(
                    date: _selected,
                    groupByPerson: true,
                    teamOnly: true,
                    teamDepartments: session.careDepartmentNames,
                    onDaysChanged: (days) => _setProjectDays(days, team: true),
                  ),
                ),
              Offstage(
                offstage: true,
                child: ProjectCalendarTasks(
                  date: _selected,
                  onDaysChanged: (days) => _setProjectDays(days, team: false),
                ),
              ),
              if (teamOn)
                ProjectCalendarTasks(
                  date: _selected,
                  groupByPerson: true,
                  teamOnly: true,
                  teamDepartments: session.careDepartmentNames,
                )
              else if (punchOn)
                _DayCard(
                  date: _selected,
                  shifts: shifts,
                  worked: worked,
                  upcoming: false,
                  isToday: isSameDay(_selected, today),
                )
              else
                ProjectCalendarTasks(date: _selected),
            ],
          ),
        ),
      ],
    );
  }

  Duration _worked(List<Shift> shifts, DateTime now) {
    var total = Duration.zero;
    for (final shift in shifts) {
      total += shift.elapsedAt(now);
    }
    return total;
  }
}

class _PaneTabs extends StatelessWidget {
  const _PaneTabs({
    required this.showPunch,
    required this.showTeam,
    required this.punch,
    required this.team,
    required this.onPunch,
    required this.onTask,
    required this.onTeam,
  });

  final bool showPunch;
  final bool showTeam;
  final bool punch;
  final bool team;
  final VoidCallback onPunch;
  final VoidCallback onTask;
  final VoidCallback onTeam;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (showPunch) ...[
          _PaneTab(label: 'Punch', selected: punch, onTap: onPunch),
          const SizedBox(width: 8),
        ],
        _PaneTab(label: 'Task', selected: !punch && !team, onTap: onTask),
        if (showTeam) ...[
          const SizedBox(width: 8),
          _PaneTab(label: 'Team task', selected: team, onTap: onTeam),
        ],
      ],
    );
  }
}

class _PaneTab extends StatelessWidget {
  const _PaneTab({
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
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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

class _MonthButton extends StatelessWidget {
  const _MonthButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.panel,
      shape: const CircleBorder(side: BorderSide(color: AlphaColors.line)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, color: AlphaColors.white, size: 22),
        ),
      ),
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.today,
    required this.selected,
    required this.hasPunch,
    required this.hasTask,
    required this.missed,
    required this.onSelect,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final bool Function(DateTime day) hasPunch;
  final bool Function(DateTime day) hasTask;
  final bool Function(DateTime day) missed;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month);
    final days = DateTime(month.year, month.month + 1, 0).day;
    final lead = first.weekday - 1;
    final cells = lead + days;
    final rows = (cells / 7).ceil();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 12),
      decoration: alphaPanel(),
      child: Column(
        children: [
          Row(
            children: [
              for (final label in const [
                'MON',
                'TUE',
                'WED',
                'THU',
                'FRI',
                'SAT',
                'SUN',
              ])
                Expanded(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: AlphaType.mark(
                      9,
                      color: AlphaColors.mute,
                      tracking: 0,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (var row = 0; row < rows; row++)
            Row(
              children: [
                for (var column = 0; column < 7; column++)
                  Expanded(child: _cell(row * 7 + column - lead, days)),
              ],
            ),
        ],
      ),
    );
  }

  Widget _cell(int index, int days) {
    if (index < 0 || index >= days) return const SizedBox(height: 48);
    final day = DateTime(month.year, month.month, index + 1);
    final chosen = isSameDay(day, selected);
    final current = isSameDay(day, today);
    final future = day.isAfter(today);
    final punched = !future && hasPunch(day);
    final tasked = hasTask(day);
    final missedOut = punched && missed(day);
    final marked = tasked || punched;
    return Padding(
      padding: const EdgeInsets.all(3),
      child: Material(
        color: chosen ? AlphaColors.white : Colors.transparent,
        shape: CircleBorder(
          side: BorderSide(
            color: current && !chosen ? AlphaColors.white : Colors.transparent,
          ),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => onSelect(day),
          child: SizedBox(
            height: 42,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${day.day}',
                  style: AlphaType.figures(
                    14,
                    color: chosen ? AlphaColors.black : AlphaColors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: !marked
                        ? Colors.transparent
                        : missedOut
                        ? AlphaColors.warning
                        : chosen
                        ? AlphaColors.black
                        : AlphaColors.white,
                    shape: BoxShape.circle,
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

String? _punchedBy(String note) {
  return switch (note.trim().toLowerCase()) {
    'punched in by team lead' => 'Punched in by team lead',
    'punched in by admin' => 'Punched in by admin',
    _ => null,
  };
}

class _DayCard extends StatelessWidget {
  const _DayCard({
    required this.date,
    required this.shifts,
    required this.worked,
    required this.upcoming,
    required this.isToday,
  });

  final DateTime date;
  final List<Shift> shifts;
  final Duration worked;
  final bool upcoming;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final missed = shifts.any((shift) => shift.missedOut);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: alphaPanel(bright: isToday),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                formatDay(date),
                style: AlphaType.body(
                  13,
                  weight: FontWeight.w700,
                  tracking: 0.6,
                ),
              ),
              if (missed) ...[const SizedBox(width: 8), const _MissedDot()],
              const Spacer(),
              if (shifts.isNotEmpty)
                Text(
                  formatHours(worked),
                  style: AlphaType.body(
                    13,
                    color: AlphaColors.mist,
                    weight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (upcoming)
            Text('Not yet', style: AlphaType.body(14, color: AlphaColors.mute))
          else if (shifts.isEmpty)
            Text('No punch', style: AlphaType.body(14, color: AlphaColors.mute))
          else
            for (final shift in shifts)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 2,
                  children: [
                    Text(
                      'In  ${formatHm(shift.start)}',
                      style: AlphaType.body(15, weight: FontWeight.w600),
                    ),
                    Text(
                      'Out  ${shift.end == null ? 'Still in' : formatHm(shift.end!)}',
                      style: AlphaType.body(15, weight: FontWeight.w600),
                    ),
                    if (_punchedBy(shift.note) != null)
                      Text(
                        _punchedBy(shift.note)!,
                        style: AlphaType.body(
                          13,
                          color: AlphaColors.mist,
                          weight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _TeamTasks extends StatelessWidget {
  const _TeamTasks({
    required this.date,
    required this.future,
    required this.tasks,
  });

  final DateTime date;
  final bool future;
  final List<OfficeTask> tasks;

  @override
  Widget build(BuildContext context) {
    final grouped = <String, List<OfficeTask>>{};
    for (final item in tasks) {
      final name = item.task.assignee.trim();
      grouped
          .putIfAbsent(name.isEmpty ? item.employeeId : name, () => [])
          .add(item);
    }
    final names = grouped.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (future) ...[
          const SizedBox(height: 16),
          _FutureHeading(date: date),
          const SizedBox(height: 16),
        ],
        if (names.isEmpty)
          Text(
            future ? 'No task yet.' : 'No task.',
            style: AlphaType.body(14, color: AlphaColors.mute),
          )
        else
          for (final name in names) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 6),
              child: Text(
                name,
                style: AlphaType.body(16, weight: FontWeight.w700),
              ),
            ),
            for (final entry in grouped[name]!.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _TaskTile(
                  number: entry.$1 + 1,
                  task: entry.$2.task,
                  own:
                      entry.$2.employeeId.trim().toUpperCase() ==
                      (SessionScope.of(context).account?.employeeId
                              .trim()
                              .toUpperCase() ??
                          ''),
                ),
              ),
          ],
      ],
    );
  }
}

class _TasksOnDay extends StatelessWidget {
  const _TasksOnDay({
    required this.date,
    required this.tasks,
    required this.future,
    required this.canAdd,
  });

  final DateTime date;
  final List<WorkTask> tasks;
  final bool future;
  final bool canAdd;

  List<WorkTask> _byTitle(List<WorkTask> tasks) {
    final ordered = [...tasks];
    ordered.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );
    return ordered;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (future) ...[
          const SizedBox(height: 16),
          _FutureHeading(date: date),
          const SizedBox(height: 16),
        ] else ...[
          Text(
            'TASKS',
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.4),
          ),
          const SizedBox(height: 12),
        ],
        if (tasks.isEmpty)
          Text(
            future ? 'No task yet.' : 'No task.',
            style: AlphaType.body(14, color: AlphaColors.mute),
          )
        else
          for (final entry in _byTitle(tasks).indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _TaskTile(
                number: entry.$1 + 1,
                task: entry.$2,
                own: true,
                onLongPress: future && canAdd
                    ? () => _hold(context, entry.$2)
                    : null,
              ),
            ),
      ],
    );
  }

  Future<void> _hold(BuildContext context, WorkTask task) async {
    final choice = await showStudioSheet<_TaskHold>(
      context,
      builder: (context) => _TaskHoldSheet(title: task.title),
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case _TaskHold.edit:
        await showStudioSheet<void>(
          context,
          builder: (context) => TaskComposer(task: task),
        );
      case _TaskHold.delete:
        SessionScope.of(context).deleteFutureTask(task.id);
    }
  }
}

class _FutureHeading extends StatelessWidget {
  const _FutureHeading({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text('${date.day}', style: AlphaType.figures(40)),
        const SizedBox(width: 12),
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            '${weekdayShort(date)}  ${monthShort(date)}',
            style: AlphaType.mark(13, color: AlphaColors.mist, tracking: 1.4),
          ),
        ),
      ],
    );
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({
    required this.number,
    required this.task,
    this.own = false,
    this.onLongPress,
  });

  final int number;
  final WorkTask task;
  final bool own;
  final VoidCallback? onLongPress;

  String? _assignedLine(BuildContext context) {
    final line = assignedByLine(task.assignedBy);
    if (line == null) return null;
    final session = SessionScope.of(context);
    final selfAssigned =
        own && session.isCare && line == 'Assigned by Team Lead';
    if (selfAssigned) return null;
    return line;
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: InkWell(
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(20),
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$number.',
                  style: AlphaType.figures(
                    14,
                    color: task.done ? AlphaColors.mute : AlphaColors.white,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.done ? '${task.title}  ·  Done' : task.title,
                        style: AlphaType.body(
                          14,
                          weight: FontWeight.w600,
                          color: task.done
                              ? AlphaColors.mute
                              : AlphaColors.white,
                        ),
                      ),
                      if (_assignedLine(context) != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          _assignedLine(context)!,
                          style: AlphaType.body(
                            12,
                            color: AlphaColors.mist,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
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

enum _TaskHold { edit, delete }

class _TaskHoldSheet extends StatelessWidget {
  const _TaskHoldSheet({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text(title, style: AlphaType.body(18, weight: FontWeight.w700)),
          const SizedBox(height: 18),
          _HoldButton(
            label: 'EDIT',
            filled: true,
            onTap: () => Navigator.of(context).pop(_TaskHold.edit),
          ),
          const SizedBox(height: 10),
          _HoldButton(
            label: 'DELETE',
            filled: false,
            onTap: () => Navigator.of(context).pop(_TaskHold.delete),
          ),
        ],
      ),
    );
  }
}

class _HoldButton extends StatelessWidget {
  const _HoldButton({
    required this.label,
    required this.filled,
    required this.onTap,
  });

  final String label;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: filled ? AlphaColors.white : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: filled ? AlphaColors.white : AlphaColors.line,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: AlphaType.mark(
                12,
                color: filled ? AlphaColors.black : AlphaColors.white,
                tracking: 1.6,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MissedDot extends StatelessWidget {
  const _MissedDot();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Punch out missed',
      child: const SizedBox(
        width: 8,
        height: 8,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AlphaColors.warning,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}
