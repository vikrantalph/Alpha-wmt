import 'package:material_ui/material_ui.dart';

import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../core/widgets/sheets.dart';

class AdminView extends StatelessWidget {
  const AdminView({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final people = session.roster;
    final tasks = session.tasks;

    return Scaffold(
      backgroundColor: AlphaColors.black,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 20, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.arrow_back,
                      color: AlphaColors.white,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'STUDIO DESK',
                          style: AlphaType.mark(
                            11,
                            color: AlphaColors.mist,
                            tracking: 2,
                          ),
                        ),
                        Text('Admin', style: AlphaType.display(36)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                children: [
                  Text(
                    'Punch anyone in or out, then assign or remove the day’s work.',
                    style: AlphaType.body(14, color: AlphaColors.mute),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    'PUNCH',
                    style: AlphaType.mark(
                      11,
                      color: AlphaColors.mist,
                      tracking: 2,
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (final person in people) ...[
                    _PersonCard(person: person),
                    const SizedBox(height: 10),
                  ],
                  if (session.corrections.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'CORRECTIONS',
                      style: AlphaType.mark(
                        11,
                        color: AlphaColors.mist,
                        tracking: 2,
                      ),
                    ),
                    const SizedBox(height: 10),
                    for (final request in session.corrections) ...[
                      _CorrectionRow(request: request),
                      const SizedBox(height: 10),
                    ],
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'TASKS',
                          style: AlphaType.mark(
                            11,
                            color: AlphaColors.mist,
                            tracking: 2,
                          ),
                        ),
                      ),
                      _AssignButton(
                        onPressed: () => _openAssign(context, people),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (tasks.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      decoration: alphaPanel(),
                      child: Text(
                        'No tasks on the floor.',
                        textAlign: TextAlign.center,
                        style: AlphaType.body(14, color: AlphaColors.mute),
                      ),
                    )
                  else
                    for (final task in tasks) ...[
                      _TaskRow(task: task),
                      const SizedBox(height: 10),
                    ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openAssign(BuildContext context, List<FloorStatus> people) {
    return showStudioSheet<void>(
      context,
      builder: (context) => _AssignSheet(people: people),
    );
  }
}

class _PersonCard extends StatelessWidget {
  const _PersonCard({required this.person});

  final FloorStatus person;

  @override
  Widget build(BuildContext context) {
    final status = person.onLeave
        ? 'On leave · ${person.leaveReason == null ? 'Off' : leaveLabel(person.leaveReason!)}'
        : person.late && person.punchedInAt != null
        ? 'Late · in since ${formatHm(person.punchedInAt!)}'
        : person.inStudio && person.punchedInAt != null
        ? 'In since ${formatHm(person.punchedInAt!)}'
        : person.note != null
        ? person.note!
        : person.lastOut != null
        ? 'Out · ${formatHm(person.lastOut!)}'
        : 'Off the floor';

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: alphaPanel(bright: person.inStudio),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  person.name,
                  style: AlphaType.body(16, weight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  '${person.role}  ·  $status',
                  style: AlphaType.body(12, color: AlphaColors.mute),
                ),
                const SizedBox(height: 6),
                Text(formatHours(person.worked), style: AlphaType.figures(20)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            children: [
              if (person.onLeave)
                _PunchButton(
                  label: 'BACK',
                  filled: true,
                  onPressed: () => SessionScope.of(context).setLeave(person.id),
                )
              else ...[
                _PunchButton(
                  label: person.inStudio ? 'OUT' : 'IN',
                  filled: !person.inStudio,
                  onPressed: () =>
                      SessionScope.of(context).togglePerson(person.id),
                ),
                const SizedBox(height: 8),
                GestureDetector(
                  onTap: () => _pickLeave(context, person.id),
                  child: Text(
                    'LEAVE',
                    style: AlphaType.mark(
                      10,
                      color: AlphaColors.mist,
                      tracking: 1.2,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> _pickLeave(BuildContext context, String id) async {
  final reason = await showStudioSheet<LeaveReason>(
    context,
    builder: (context) => const _LeaveReasonSheet(),
  );
  if (reason != null && context.mounted) {
    SessionScope.of(context).setLeave(id, reason: reason);
  }
}

class _LeaveReasonSheet extends StatelessWidget {
  const _LeaveReasonSheet();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text('Why leave?', style: AlphaType.display(34)),
          const SizedBox(height: 16),
          for (final reason in LeaveReason.values) ...[
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context, reason),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AlphaColors.white,
                  side: const BorderSide(color: AlphaColors.white),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(
                  leaveLabel(reason),
                  style: AlphaType.body(15, weight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

class _CorrectionRow extends StatelessWidget {
  const _CorrectionRow({required this.request});

  final CorrectionRequest request;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: alphaPanel(),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${request.personName.split(' ').first} · ${formatHm(request.claimedOut)}',
                  style: AlphaType.body(15, weight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  request.note,
                  style: AlphaType.body(13, color: AlphaColors.mist),
                ),
              ],
            ),
          ),
          if (request.approved)
            Text('Approved', style: AlphaType.body(12, color: AlphaColors.mute))
          else
            GestureDetector(
              onTap: () =>
                  SessionScope.of(context).approveCorrection(request.id),
              child: Text('APPROVE', style: AlphaType.mark(11, tracking: 1.2)),
            ),
        ],
      ),
    );
  }
}

class _PunchButton extends StatelessWidget {
  const _PunchButton({
    required this.label,
    required this.filled,
    required this.onPressed,
  });

  final String label;
  final bool filled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? AlphaColors.white : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: const BorderSide(color: AlphaColors.white),
      ),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Text(
            label,
            style: AlphaType.mark(
              11,
              color: filled ? AlphaColors.black : AlphaColors.white,
              tracking: 1.2,
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({required this.task});

  final WorkTask task;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      decoration: alphaPanel(),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  style:
                      AlphaType.body(
                        15,
                        weight: FontWeight.w700,
                        color: task.done ? AlphaColors.mute : AlphaColors.white,
                      ).copyWith(
                        decoration: task.done
                            ? TextDecoration.lineThrough
                            : TextDecoration.none,
                        decorationColor: AlphaColors.mute,
                      ),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    task.assignee,
                    if (task.project != null && task.project!.isNotEmpty)
                      task.project!,
                    if (task.lane.isNotEmpty) task.lane,
                    task.timeLabel,
                  ].join('  ·  '),
                  style: AlphaType.body(12, color: AlphaColors.mute),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => SessionScope.of(context).removeTask(task.id),
            icon: const Icon(Icons.close, color: AlphaColors.white, size: 18),
            tooltip: 'Remove task',
          ),
        ],
      ),
    );
  }
}

class _AssignButton extends StatelessWidget {
  const _AssignButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.white,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Text(
            'ASSIGN',
            style: AlphaType.mark(11, color: AlphaColors.black, tracking: 1.4),
          ),
        ),
      ),
    );
  }
}

class _AssignSheet extends StatefulWidget {
  const _AssignSheet({required this.people});

  final List<FloorStatus> people;

  @override
  State<_AssignSheet> createState() => _AssignSheetState();
}

class _AssignSheetState extends State<_AssignSheet> {
  final _title = TextEditingController();
  String _lane = 'Creative';
  TaskPriority _priority = TaskPriority.normal;
  String _due = 'Today · 17:00';
  late String _assignee = widget.people.first.name;

  @override
  void initState() {
    super.initState();
    _title.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = _title.text.trim().isNotEmpty;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text('Assign a task', style: AlphaType.display(34)),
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
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final person in widget.people)
                _Choice(
                  label: person.name.split(' ').first,
                  selected: _assignee == person.name,
                  onTap: () => setState(() => _assignee = person.name),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final due in const [
                'Today · 11:30',
                'Today · 15:30',
                'Today · 17:00',
                'Tomorrow · 10:00',
              ])
                _Choice(
                  label: due,
                  selected: _due == due,
                  onTap: () => setState(() => _due = due),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              for (final priority in TaskPriority.values)
                _Choice(
                  label: priorityLabel(priority),
                  selected: _priority == priority,
                  onTap: () => setState(() => _priority = priority),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              for (final lane in const ['Creative', 'Tech', 'Marketing'])
                _Choice(
                  label: lane,
                  selected: _lane == lane,
                  onTap: () => setState(() => _lane = lane),
                ),
            ],
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: Material(
              color: ready ? AlphaColors.white : AlphaColors.ghost,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                onTap: ready
                    ? () {
                        SessionScope.of(context).assignTask(
                          title: _title.text,
                          lane: _lane,
                          assignee: _assignee,
                          priority: _priority,
                          dueLabel: _due,
                        );
                        Navigator.pop(context);
                      }
                    : null,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'ASSIGN',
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

class _Choice extends StatelessWidget {
  const _Choice({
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
