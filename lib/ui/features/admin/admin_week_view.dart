import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/office_directory.dart';
import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/format.dart';
import '../time/project_calendar_tasks.dart';

class AdminWeekView extends StatefulWidget {
  const AdminWeekView({super.key});

  @override
  State<AdminWeekView> createState() => _AdminWeekViewState();
}

class _DayPerson {
  const _DayPerson({
    required this.name,
    required this.shifts,
    required this.worked,
  });

  final String name;
  final List<Shift> shifts;
  final Duration worked;
}

enum _CalendarPane { punch, task }

class _AdminWeekViewState extends State<AdminWeekView> with ReloadOnRefresh {
  List<OfficePerson> _roster = const [];
  List<PunchMark> _marks = const [];
  List<OfficeTask> _tasks = const [];
  bool _loading = true;
  String? _error;
  late DateTime _month;
  late DateTime _selected;
  _CalendarPane _pane = _CalendarPane.punch;
  Set<DateTime> _projectDays = const {};

  @override
  void initState() {
    super.initState();
    final today = dateOnly(DateTime.now());
    _month = DateTime(today.year, today.month);
    _selected = today;
    _load();
  }

  void _shiftMonth(int delta) {
    final next = DateTime(_month.year, _month.month + delta);
    final today = dateOnly(DateTime.now());
    setState(() {
      _month = next;
      _loading = true;
      if (_selected.year == next.year && _selected.month == next.month) {
        return;
      }
      if (today.year == next.year && today.month == next.month) {
        _selected = today;
        return;
      }
      _selected = next;
    });
    _load();
  }

  @override
  Future<void> reloadView() => _load();

  Future<void> _load() async {
    final start = DateTime(_month.year, _month.month);
    final end = DateTime(_month.year, _month.month + 1);
    final people = await OfficeDirectory.people();
    final marks = await OfficeDirectory.punches(start, end);
    final tasks = await OfficeDirectory.tasks();
    if (!mounted) return;
    if (people == null || marks == null) {
      setState(() {
        _loading = false;
        _error = 'Month records were not loaded.';
      });
      return;
    }
    setState(() {
      _loading = false;
      _error = null;
      _roster = people;
      _marks = marks;
      _tasks = tasks ?? const [];
    });
  }

  bool _hasPunch(DateTime day) {
    return _marks.any(
      (mark) => !AppConst.isAdmin(mark.employeeId) && isSameDay(mark.at, day),
    );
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

  List<OfficeTask> _tasksOn(DateTime day) {
    final rows = [
      for (final item in _tasks)
        if (!AppConst.isAdmin(item.employeeId) && _taskOn(item.task, day)) item,
    ];
    rows.sort((a, b) {
      final byName = _personName(a)
          .toLowerCase()
          .compareTo(_personName(b).toLowerCase());
      if (byName != 0) return byName;
      return a.task.title.toLowerCase().compareTo(b.task.title.toLowerCase());
    });
    return rows;
  }

  String _personName(OfficeTask item) {
    final name = item.task.assignee.trim();
    return name.isEmpty ? item.employeeId : name;
  }

  List<(String, List<OfficeTask>)> _tasksByName(DateTime day) {
    final grouped = <String, List<OfficeTask>>{};
    for (final item in _tasksOn(day)) {
      grouped.putIfAbsent(_personName(item), () => []).add(item);
    }
    final names = grouped.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return [for (final name in names) (name, grouped[name]!)];
  }

  List<_DayPerson> _peopleOn(DateTime day, DateTime now) {
    final names = <String, String>{
      for (final person in _roster) person.employeeId: person.name,
    };
    final byId = <String, List<PunchMark>>{};
    for (final mark in _marks) {
      if (!isSameDay(mark.at, day)) continue;
      byId.putIfAbsent(mark.employeeId, () => []).add(mark);
      names.putIfAbsent(mark.employeeId, () => mark.name);
    }
    final rows = <_DayPerson>[];
    for (final entry in names.entries) {
      if (AppConst.isAdmin(entry.key)) continue;
      final shifts = OfficeDirectory.pairShifts(byId[entry.key] ?? const []);
      rows.add(
        _DayPerson(
          name: entry.value,
          shifts: shifts,
          worked: OfficeDirectory.worked(shifts, now),
        ),
      );
    }
    rows.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final today = dateOnly(DateTime.now());
    final future = dateOnly(_selected).isAfter(today);
    final people = future
        ? const <_DayPerson>[]
        : _peopleOn(_selected, DateTime.now());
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
                          monthShort(_month),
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
          child: RefreshIndicator(
            color: AlphaColors.black,
            backgroundColor: AlphaColors.white,
            onRefresh: _load,
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AlphaColors.white),
                  )
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 28, 20, 96),
                    children: [
                      if (_error != null)
                        Text(
                          _error!,
                          style: AlphaType.body(14, color: AlphaColors.mist),
                        )
                      else ...[
                        _MonthGrid(
                          month: _month,
                          today: today,
                          selected: _selected,
                          marked: (day) =>
                              _hasPunch(day) ||
                              _projectDays.contains(dateOnly(day)),
                          onSelect: (day) =>
                              setState(() => _selected = dateOnly(day)),
                        ),
                        const SizedBox(height: 20),
                        _PaneTabs(
                          showPunch: !future,
                          punch: !future && _pane == _CalendarPane.punch,
                          onPunch: () =>
                              setState(() => _pane = _CalendarPane.punch),
                          onTask: () =>
                              setState(() => _pane = _CalendarPane.task),
                        ),
                        const SizedBox(height: 16),
                        Offstage(
                          offstage: true,
                          child: ProjectCalendarTasks(
                            date: _selected,
                            groupByPerson: true,
                            onDaysChanged: (days) {
                              if (!mounted) return;
                              if (_projectDays.length == days.length &&
                                  _projectDays.containsAll(days)) {
                                return;
                              }
                              setState(() => _projectDays = days);
                            },
                          ),
                        ),
                        if (!future && _pane == _CalendarPane.punch) ...[
                          if (people.isEmpty)
                            Text(
                              'No one is on the studio list.',
                              style: AlphaType.body(
                                14,
                                color: AlphaColors.mute,
                              ),
                            )
                          else
                            for (final person in people)
                              _PersonDay(person: person),
                        ] else ...[
                          ProjectCalendarTasks(
                            date: _selected,
                            groupByPerson: true,
                          ),
                        ],
                      ],
                    ],
                  ),
          ),
        ),
      ],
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
    required this.marked,
    required this.onSelect,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final bool Function(DateTime day) marked;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month);
    final days = DateTime(month.year, month.month + 1, 0).day;
    final lead = first.weekday - 1;
    final rows = ((lead + days) / 7).ceil();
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
    final punched = marked(day);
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
                    color: !punched
                        ? Colors.transparent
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

class _PaneTabs extends StatelessWidget {
  const _PaneTabs({
    required this.showPunch,
    required this.punch,
    required this.onPunch,
    required this.onTask,
  });

  final bool showPunch;
  final bool punch;
  final VoidCallback onPunch;
  final VoidCallback onTask;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (showPunch) ...[
          _PaneTab(label: 'Punch', selected: punch, onTap: onPunch),
          const SizedBox(width: 8),
        ],
        _PaneTab(label: 'Task', selected: !punch, onTap: onTask),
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

class _NameTasks extends StatelessWidget {
  const _NameTasks({required this.name, required this.tasks});

  final String name;
  final List<OfficeTask> tasks;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: alphaPanel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: AlphaType.body(16, weight: FontWeight.w700),
                ),
              ),
              Text(
                '${tasks.length}',
                style: AlphaType.figures(16, color: AlphaColors.mist),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final entry in tasks.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${entry.$1 + 1}.',
                    style: AlphaType.figures(
                      14,
                      color: entry.$2.task.done
                          ? AlphaColors.mute
                          : AlphaColors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      entry.$2.task.done
                          ? '${entry.$2.task.title}  ·  Done'
                          : entry.$2.task.title,
                      style: AlphaType.body(
                        14,
                        weight: FontWeight.w600,
                        color: entry.$2.task.done
                            ? AlphaColors.mute
                            : AlphaColors.white,
                      ),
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

class _PersonDay extends StatelessWidget {
  const _PersonDay({required this.person});

  final _DayPerson person;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: alphaPanel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  person.name,
                  style: AlphaType.body(16, weight: FontWeight.w700),
                ),
              ),
              if (person.shifts.isNotEmpty)
                Text(
                  formatHours(person.worked),
                  style: AlphaType.figures(16, color: AlphaColors.mist),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (person.shifts.isEmpty)
            Text('No punch', style: AlphaType.body(14, color: AlphaColors.mute))
          else
            for (final shift in person.shifts) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  'In  ${formatHm(shift.start)}    Out  ${shift.end == null ? 'Still in' : formatHm(shift.end!)}',
                  style: AlphaType.body(14, weight: FontWeight.w600),
                ),
              ),
              if (shift.note.trim().toLowerCase() == 'punched in by team lead')
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Punched in by team lead',
                    style: AlphaType.body(13, weight: FontWeight.w700),
                  ),
                ),
              if (shift.note.trim().toLowerCase() == 'late approval')
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Late approval',
                    style: AlphaType.body(13, weight: FontWeight.w700),
                  ),
                ),
            ],
        ],
      ),
    );
  }
}
