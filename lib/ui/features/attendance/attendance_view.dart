// table_calendar still draws its controls with the previous Material library.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as ink;
import 'package:material_ui/material_ui.dart';
import 'package:table_calendar/table_calendar.dart' hide isSameDay;

import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../core/widgets/motion.dart';
import '../../core/widgets/sheets.dart';
import '../../session/session_controller.dart';

class AttendanceView extends StatefulWidget {
  const AttendanceView({super.key});

  @override
  State<AttendanceView> createState() => _AttendanceViewState();
}

class _AttendanceViewState extends State<AttendanceView> {
  bool _month = false;
  DateTime? _visible;
  DateTime? _selected;

  DateTime _focusedDay(DateTime now) => _visible ?? now;

  DateTime _selectedDay(DateTime now) {
    final focused = _focusedDay(now);
    final selected = _selected;
    if (selected != null &&
        selected.year == focused.year &&
        selected.month == focused.month) {
      return dateOnly(selected);
    }
    if (now.year == focused.year && now.month == focused.month) {
      return dateOnly(now);
    }
    return DateTime(focused.year, focused.month);
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final days = _month ? session.month : session.week;
    final hours = _month ? session.monthWorked : session.weekWorked;
    return Column(
      children: [
        ColoredBox(
          color: AlphaColors.black,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: SizedBox(
                  width: double.infinity,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _month ? 'THIS MONTH' : 'THIS WEEK',
                        style: AlphaType.mark(
                          11,
                          color: AlphaColors.mist,
                          tracking: 2,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _RangeChip(
                            label: 'Week',
                            selected: !_month,
                            onTap: () => setState(() => _month = false),
                          ),
                          const SizedBox(width: 8),
                          _RangeChip(
                            label: 'Month',
                            selected: _month,
                            onTap: () => setState(() => _month = true),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(formatHours(hours), style: AlphaType.figures(56)),
                      Text(
                        'Target is 8 hours a day. Past that is overtime.',
                        style: AlphaType.body(14, color: AlphaColors.mute),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!_month) ...[
                      RiseIn(child: _WeekChart(days: days)),
                      const SizedBox(height: 18),
                      for (var index = 0; index < days.length; index++)
                        RiseIn(
                          delay: Duration(milliseconds: 50 * index),
                          child: _DayRow(day: days[index]),
                        ),
                    ] else
                      _MonthPlan(
                        session: session,
                        focused: _focusedDay(session.now),
                        selected: _selectedDay(session.now),
                        onSelect: (day) => setState(() {
                          _selected = day;
                          _visible = day;
                        }),
                        onPageChanged: (day) => setState(() => _visible = day),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _WeekChart extends StatelessWidget {
  const _WeekChart({required this.days});

  final List<DayRecord> days;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
      decoration: alphaPanel(),
      child: SizedBox(
        height: 140,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final day in days)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 500),
                        curve: Curves.easeOutCubic,
                        height: day.upcoming
                            ? 10
                            : 12 +
                                  88 *
                                      (day.worked.inMinutes / 600).clamp(
                                        0.0,
                                        1.0,
                                      ),
                        decoration: BoxDecoration(
                          color: day.upcoming
                              ? Colors.transparent
                              : day.isToday
                              ? AlphaColors.white
                              : const Color(0xFF3C3C3C),
                          borderRadius: BorderRadius.circular(8),
                          border: day.upcoming
                              ? Border.all(color: AlphaColors.line)
                              : null,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        weekdayShort(day.date),
                        style: AlphaType.body(
                          10,
                          color: day.isToday
                              ? AlphaColors.white
                              : AlphaColors.mute,
                          tracking: 0.8,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({required this.day});

  final DayRecord day;

  @override
  Widget build(BuildContext context) {
    final status = day.upcoming
        ? 'Upcoming'
        : !day.logged
        ? 'No punch'
        : day.overtime
        ? 'Overtime'
        : day.isToday && day.lastOut == null
        ? 'On the floor'
        : day.late
        ? 'Late'
        : 'On time';
    final span = day.firstIn == null
        ? '—'
        : '${formatHm(day.firstIn!)}  –  ${day.lastOut == null ? 'now' : formatHm(day.lastOut!)}';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: alphaPanel(bright: day.isToday),
      child: Row(
        children: [
          SizedBox(
            width: 92,
            child: Text(
              formatDay(day.date),
              style: AlphaType.body(12, weight: FontWeight.w700, tracking: 0.6),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(span, style: AlphaType.body(14, weight: FontWeight.w600)),
                Text(
                  status,
                  style: AlphaType.body(12, color: AlphaColors.mute),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                day.worked == Duration.zero && !day.logged
                    ? '—'
                    : formatHours(day.worked),
                style: AlphaType.body(14, weight: FontWeight.w700),
              ),
              if (day.isToday && day.logged && day.lastOut == null)
                GestureDetector(
                  onTap: () => requestMissedPunch(context),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Forgot out',
                      style: AlphaType.body(
                        11,
                        color: AlphaColors.white,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RangeChip extends StatelessWidget {
  const _RangeChip({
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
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
            12,
            color: selected ? AlphaColors.black : AlphaColors.white,
            weight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

Future<void> requestMissedPunch(BuildContext context) {
  return showStudioSheet<void>(
    context,
    builder: (context) => const _CorrectionSheet(),
  );
}

class _CorrectionSheet extends StatefulWidget {
  const _CorrectionSheet();

  @override
  State<_CorrectionSheet> createState() => _CorrectionSheetState();
}

class _CorrectionSheetState extends State<_CorrectionSheet> {
  final _note = TextEditingController(text: 'I forgot to punch out');
  int _hour = 19;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text('Missed punch', style: AlphaType.display(34)),
          const SizedBox(height: 8),
          Text(
            'An admin has to approve this before the day closes.',
            style: AlphaType.body(14, color: AlphaColors.mist),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              for (final hour in const [17, 18, 19, 20])
                _RangeChip(
                  label: formatHm(DateTime(2026, 1, 1, hour)),
                  selected: _hour == hour,
                  onTap: () => setState(() => _hour = hour),
                ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _note,
            minLines: 2,
            maxLines: 2,
            style: AlphaType.body(15),
            decoration: const InputDecoration(hintText: 'What happened'),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () {
                final now = DateTime.now();
                SessionScope.of(context).requestCorrection(
                  claimedOut: DateTime(now.year, now.month, now.day, _hour),
                  note: _note.text,
                );
                Navigator.pop(context);
              },
              child: Text(
                'Send for approval',
                style: AlphaType.mark(
                  13,
                  color: AlphaColors.black,
                  tracking: 1.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthPlan extends StatelessWidget {
  const _MonthPlan({
    required this.session,
    required this.focused,
    required this.selected,
    required this.onSelect,
    required this.onPageChanged,
  });

  final SessionController session;
  final DateTime focused;
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<DateTime> onPageChanged;

  @override
  Widget build(BuildContext context) {
    final notes = session.notesOn(selected);
    final tasks = session.tasksOn(selected);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Calendar(
          session: session,
          focused: focused,
          selected: selected,
          onSelect: onSelect,
          onPageChanged: onPageChanged,
        ),
        const SizedBox(height: 16),
        Text(
          formatDay(selected),
          style: AlphaType.body(18, weight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _PlanButton(
                label: 'Add note',
                onPressed: () => _openPlan(
                  context,
                  title: 'Note',
                  hint: 'What should this day remember?',
                  action: 'Add note',
                  onSave: (body) => session.addDayNote(selected, body),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _PlanButton(
                label: 'Add task',
                onPressed: () => _openPlan(
                  context,
                  title: 'Task',
                  hint: 'What needs doing?',
                  action: 'Add task',
                  onSave: (body) => session.addPlanTask(selected, body),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (notes.isEmpty && tasks.isEmpty)
          Text(
            'Nothing planned.',
            style: AlphaType.body(14, color: AlphaColors.mute),
          )
        else ...[
          for (final note in notes)
            _PlanRow(
              kind: 'Note',
              body: note.body,
              onRemove: () => session.removeDayNote(note.id),
            ),
          for (final task in tasks)
            _PlanRow(
              kind: 'Task',
              body: task.title,
              onRemove: () => session.removeTask(task.id),
            ),
        ],
      ],
    );
  }

  Future<void> _openPlan(
    BuildContext context, {
    required String title,
    required String hint,
    required String action,
    required ValueChanged<String> onSave,
  }) {
    return showStudioSheet<void>(
      context,
      builder: (context) =>
          _PlanSheet(title: title, hint: hint, action: action, onSave: onSave),
    );
  }
}

class _Calendar extends StatelessWidget {
  const _Calendar({
    required this.session,
    required this.focused,
    required this.selected,
    required this.onSelect,
    required this.onPageChanged,
  });

  static final _firstDay = DateTime(2024);
  static final _lastDay = DateTime(2030, 12, 31);

  final SessionController session;
  final DateTime focused;
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<DateTime> onPageChanged;

  @override
  Widget build(BuildContext context) {
    final dayStyle = AlphaType.figures(13);
    final mutedDay = AlphaType.body(
      10,
      color: AlphaColors.mute,
      weight: FontWeight.w700,
      tracking: 0.6,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
      decoration: alphaPanel(),
      child: ink.Material(
        type: ink.MaterialType.transparency,
        child: TableCalendar<String>(
          firstDay: _firstDay,
          lastDay: _lastDay,
          focusedDay: focused,
          currentDay: session.now,
          calendarFormat: CalendarFormat.month,
          availableCalendarFormats: const {CalendarFormat.month: 'Month'},
          startingDayOfWeek: StartingDayOfWeek.monday,
          sixWeekMonthsEnforced: true,
          availableGestures: AvailableGestures.horizontalSwipe,
          rowHeight: 46,
          daysOfWeekHeight: 22,
          headerStyle: HeaderStyle(
            formatButtonVisible: false,
            titleCentered: true,
            leftChevronIcon: const Icon(
              Icons.chevron_left,
              color: AlphaColors.white,
            ),
            rightChevronIcon: const Icon(
              Icons.chevron_right,
              color: AlphaColors.white,
            ),
            titleTextStyle: AlphaType.figures(18),
          ),
          daysOfWeekStyle: DaysOfWeekStyle(
            dowTextFormatter: (date, _) => weekdayShort(date),
            weekdayStyle: mutedDay,
            weekendStyle: mutedDay,
          ),
          calendarStyle: CalendarStyle(
            outsideDaysVisible: false,
            cellMargin: const EdgeInsets.all(4),
            defaultTextStyle: dayStyle,
            weekendTextStyle: dayStyle,
            selectedTextStyle: AlphaType.figures(13, color: AlphaColors.black),
            todayTextStyle: dayStyle,
            defaultDecoration: const BoxDecoration(shape: BoxShape.circle),
            weekendDecoration: const BoxDecoration(shape: BoxShape.circle),
            selectedDecoration: const BoxDecoration(
              color: AlphaColors.white,
              shape: BoxShape.circle,
            ),
            todayDecoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AlphaColors.white),
            ),
            markerSize: 4,
            markersMaxCount: 1,
            markersAlignment: Alignment.bottomCenter,
            markerDecoration: const BoxDecoration(
              color: AlphaColors.white,
              shape: BoxShape.circle,
            ),
          ),
          calendarBuilders: CalendarBuilders(
            headerTitleBuilder: (context, day) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      monthShort(day),
                      style: AlphaType.mark(12, tracking: 2),
                    ),
                    Text('${day.year}', style: AlphaType.figures(22)),
                  ],
                ),
              );
            },
          ),
          selectedDayPredicate: (day) => isSameDay(day, selected),
          eventLoader: _events,
          onDaySelected: (day, _) => onSelect(day),
          onPageChanged: onPageChanged,
        ),
      ),
    );
  }

  List<String> _events(DateTime day) {
    if (session.notesOn(day).isEmpty && session.tasksOn(day).isEmpty) {
      return const [];
    }
    return const ['planned'];
  }
}

class _PlanButton extends StatelessWidget {
  const _PlanButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: AlphaType.body(
              14,
              color: AlphaColors.black,
              weight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _PlanRow extends StatelessWidget {
  const _PlanRow({
    required this.kind,
    required this.body,
    required this.onRemove,
  });

  final String kind;
  final String body;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: alphaPanel(),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kind.toUpperCase(),
                  style: AlphaType.mark(
                    10,
                    color: AlphaColors.mist,
                    tracking: 1.4,
                  ),
                ),
                const SizedBox(height: 4),
                Text(body, style: AlphaType.body(15, weight: FontWeight.w600)),
              ],
            ),
          ),
          GestureDetector(
            onTap: onRemove,
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text(
                'Remove',
                style: AlphaType.body(
                  12,
                  color: AlphaColors.white,
                  weight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanSheet extends StatefulWidget {
  const _PlanSheet({
    required this.title,
    required this.hint,
    required this.action,
    required this.onSave,
  });

  final String title;
  final String hint;
  final String action;
  final ValueChanged<String> onSave;

  @override
  State<_PlanSheet> createState() => _PlanSheetState();
}

class _PlanSheetState extends State<_PlanSheet> {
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

  @override
  Widget build(BuildContext context) {
    final ready = _body.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text(widget.title, style: AlphaType.display(34)),
          const SizedBox(height: 16),
          TextField(
            controller: _body,
            autofocus: true,
            minLines: 3,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            style: AlphaType.body(16),
            decoration: InputDecoration(hintText: widget.hint),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: Material(
              color: ready ? AlphaColors.white : AlphaColors.ghost,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                onTap: ready
                    ? () {
                        widget.onSave(_body.text);
                        Navigator.pop(context);
                      }
                    : null,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    widget.action,
                    textAlign: TextAlign.center,
                    style: AlphaType.body(
                      15,
                      color: ready ? AlphaColors.black : AlphaColors.mute,
                      weight: FontWeight.w700,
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
