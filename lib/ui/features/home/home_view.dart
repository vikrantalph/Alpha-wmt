import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../session/session_controller.dart';
import '../../core/widgets/brand_logo.dart';
import '../../core/widgets/motion.dart';
import 'punch_dial.dart';

// Floor roster, hours, and today's tasks are paused. Only punch in is shown.
// ignore_for_file: unused_element

class HomeView extends StatelessWidget {
  const HomeView({super.key, required this.onSignedOut});

  final VoidCallback onSignedOut;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final account = session.account;
    final first = account?.firstName.trim() ?? '';
    final last = account?.lastName.trim() ?? '';
    final today = session.todayShifts;
    return LayoutBuilder(
      builder: (context, constraints) {
        final short = constraints.maxHeight < 640;
        final nameSize = short ? 32.0 : 44.0;
        final floor = Column(
          children: [
            SizedBox(height: short ? 12 : 28),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  GestureDetector(
                    onLongPress: () => askFloorReset(context, onSignedOut),
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      children: [
                        if (first.isNotEmpty)
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              first,
                              style: AlphaType.display(nameSize),
                            ),
                          ),
                        if (last.isNotEmpty)
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              last,
                              style: AlphaType.display(nameSize),
                            ),
                          ),
                        if (first.isEmpty && last.isEmpty)
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              session.employee.name,
                              style: AlphaType.display(nameSize),
                            ),
                          ),
                      ],
                    ),
                  ),
                  SizedBox(height: short ? 12 : 18),
                  _TodayTimes(shifts: today),
                ],
              ),
            ),
            if (short)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: PunchDial()),
              )
            else
              const Expanded(child: Center(child: PunchDial())),
          ],
        );
        return Stack(
          children: [
            if (short) SingleChildScrollView(child: floor) else floor,
            const Positioned(top: 0, right: 4, child: _RefreshLogin()),
          ],
        );
      },
    );
  }
}

Future<void> askFloorReset(
  BuildContext context,
  VoidCallback onSignedOut,
) async {
  HapticFeedback.mediumImpact();
  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => const _ResetDialog(),
  );
  if (accepted != true || !context.mounted) return;
  await SessionScope.of(context).resetSession();
  if (!context.mounted) return;
  onSignedOut();
}

class _ResetDialog extends StatefulWidget {
  const _ResetDialog();

  @override
  State<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends State<_ResetDialog> {
  final _code = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final entered = _code.text.trim();
    if (entered.length != 4) return;
    final now = DateTime.now();
    final hourOnClock = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final hour = hourOnClock.toString().padLeft(2, '0');
    final minute = now.minute.toString().padLeft(2, '0');
    if (entered != '$hour$minute') {
      setState(() => _error = 'Code does not match.');
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ready = _code.text.trim().length == 4;
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('RESET', style: AlphaType.mark(12, tracking: 1.4)),
            const SizedBox(height: 14),
            Text('Enter a 4 digit PIN.', style: AlphaType.body(15)),
            const SizedBox(height: 16),
            TextField(
              controller: _code,
              autofocus: true,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              maxLength: 4,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: AlphaType.figures(28),
              decoration: const InputDecoration(counterText: ''),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _submit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: AlphaType.body(13, color: AlphaColors.mist)),
            ],
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(
                    'CANCEL',
                    style: AlphaType.mark(
                      13,
                      color: AlphaColors.mute,
                      tracking: 1.2,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: ready ? _submit : null,
                  child: Text(
                    'RESET',
                    style: AlphaType.mark(13, tracking: 1.2),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RefreshLogin extends StatelessWidget {
  const _RefreshLogin();

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final busy = session.refreshing;
    return IconButton(
      tooltip: 'Refresh',
      onPressed: busy
          ? null
          : () async {
              final message = await session.refreshLogin();
              if (!context.mounted || message == null) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: AlphaColors.ink,
                  content: Text(message, style: AlphaType.body(14)),
                ),
              );
            },
      icon: busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: AlphaColors.white,
              ),
            )
          : const Icon(Icons.refresh, color: AlphaColors.white, size: 22),
    );
  }
}

class _TodayTimes extends StatelessWidget {
  const _TodayTimes({required this.shifts});

  final List<Shift> shifts;

  @override
  Widget build(BuildContext context) {
    final last = shifts.isEmpty ? null : shifts.last;
    final lastIn = last?.start;
    final lastOut = last?.end;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _Stamp(label: 'IN', value: lastIn == null ? '--' : formatHm(lastIn)),
        Container(
          width: 1,
          height: 32,
          margin: const EdgeInsets.symmetric(horizontal: 22),
          color: AlphaColors.line,
        ),
        _Stamp(label: 'OUT', value: lastOut == null ? '--' : formatHm(lastOut)),
      ],
    );
  }
}

class _Stamp extends StatelessWidget {
  const _Stamp({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          style: AlphaType.mark(10, color: AlphaColors.mute, tracking: 1.6),
        ),
        const SizedBox(height: 4),
        Text(value, style: AlphaType.body(16, weight: FontWeight.w600)),
      ],
    );
  }
}

class _Narrow extends StatelessWidget {
  const _Narrow({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RiseIn(
          delay: const Duration(milliseconds: 80),
          child: _Greeting(session: session),
        ),
        const SizedBox(height: 28),
        const Center(child: PunchDial()),
        const SizedBox(height: 18),
        _StatusLine(session: session),
        const SizedBox(height: 22),
        _Stats(session: session),
        const SizedBox(height: 22),
        _Floor(session: session),
        const SizedBox(height: 22),
        _Focus(session: session),
      ],
    );
  }
}

class _Wide extends StatelessWidget {
  const _Wide({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                children: [
                  _Greeting(session: session),
                  const SizedBox(height: 12),
                  const PunchDial(),
                  const SizedBox(height: 16),
                  _StatusLine(session: session),
                ],
              ),
            ),
            const SizedBox(width: 28),
            Expanded(
              child: Column(
                children: [
                  _Stats(session: session),
                  const SizedBox(height: 18),
                  _Floor(session: session),
                  const SizedBox(height: 18),
                  _Focus(session: session),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MastheadSlot extends StatelessWidget {
  const _MastheadSlot();

  @override
  Widget build(BuildContext context) {
    return _Masthead(now: DateTime.now());
  }
}

class _FixedBar extends StatelessWidget {
  const _FixedBar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AlphaColors.black,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _Masthead extends StatelessWidget {
  const _Masthead({required this.now});

  final DateTime now;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const BrandLogo(size: 36),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            'THE ALPHA AGENCY',
            style: AlphaType.mark(11, tracking: 1.8),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Text(
          formatDay(now),
          style: AlphaType.body(12, color: AlphaColors.mute, tracking: 1.1),
        ),
      ],
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          greetingFor(DateTime.now()),
          style: AlphaType.display(40, color: AlphaColors.mist),
        ),
        Text(session.employee.firstName, style: AlphaType.display(52)),
        const SizedBox(height: 12),
        Text(
          'Every brief is an opportunity.',
          style: AlphaType.body(14, color: AlphaColors.mute),
        ),
      ],
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) {
    final onFloor = session.isOnFloor;
    final punchedIn = session.punchedInAt;
    final label = onFloor && punchedIn != null
        ? 'On the floor since ${formatHm(punchedIn)}'
        : 'Off the floor';
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        PulseDot(active: onFloor),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            label.toUpperCase(),
            style: AlphaType.body(
              12,
              color: AlphaColors.mist,
              tracking: 1.4,
              weight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _Stat(label: 'Today', value: formatHours(session.todayWorked)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _Stat(label: 'Open', value: '${session.openToday}'),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _Stat(label: 'Week', value: formatHours(session.weekWorked)),
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
      decoration: alphaPanel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: AlphaType.body(10, color: AlphaColors.mute, tracking: 1.3),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: AlphaType.figures(26)),
          ),
        ],
      ),
    );
  }
}

class _Floor extends StatelessWidget {
  const _Floor({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) {
    final mates = session.floor;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: alphaPanel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'ON THE FLOOR',
            style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.8),
          ),
          if (mates.any((mate) => mate.onLeave)) ...[
            const SizedBox(height: 8),
            Text(
              mates
                  .where((mate) => mate.onLeave)
                  .map(
                    (mate) =>
                        '${mate.name.split(' ').first} · ${mate.leaveReason == null ? 'Leave' : leaveLabel(mate.leaveReason!)}',
                  )
                  .join(', '),
              style: AlphaType.body(12, color: AlphaColors.mist),
            ),
          ],
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final mate in mates) ...[
                  _Mate(mate: mate),
                  const SizedBox(width: 14),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _mateStatus(FloorMate mate) {
  if (mate.onLeave) {
    return mate.leaveReason == null ? 'Leave' : leaveLabel(mate.leaveReason!);
  }
  if (mate.late) return 'Late';
  if (mate.inStudio) return 'In';
  return mate.note ?? 'Out';
}

class _Mate extends StatelessWidget {
  const _Mate({required this.mate});

  final FloorMate mate;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 92,
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: mate.onLeave
                    ? AlphaColors.mist
                    : mate.inStudio
                    ? AlphaColors.white
                    : AlphaColors.ghost,
              ),
            ),
            child: Text(
              initialsOf(mate.name),
              style: AlphaType.body(13, weight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            mate.name.split(' ').first,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AlphaType.body(12),
          ),
          Text(
            _mateStatus(mate),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AlphaType.body(
              11,
              color: mate.onLeave || mate.late
                  ? AlphaColors.white
                  : AlphaColors.mute,
              weight: mate.onLeave || mate.late
                  ? FontWeight.w700
                  : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _Focus extends StatelessWidget {
  const _Focus({required this.session});

  final SessionController session;

  @override
  Widget build(BuildContext context) {
    final tasks = session.myTasks.where(session.showsToday).take(3).toList();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      decoration: alphaPanel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'TODAY',
                  style: AlphaType.mark(
                    10,
                    color: AlphaColors.mist,
                    tracking: 1.8,
                  ),
                ),
              ),
              GestureDetector(
                onTap: () => session.selectTab(StudioTab.tasks),
                child: Text(
                  'SEE ALL',
                  style: AlphaType.body(
                    11,
                    tracking: 1.2,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final task in tasks)
            InkWell(
              onTap: () {
                if (session.toggleTask(task.id)) return;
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
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    _Check(done: task.done),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            task.title,
                            style:
                                AlphaType.body(
                                  15,
                                  color: task.done
                                      ? AlphaColors.mute
                                      : AlphaColors.white,
                                  weight: FontWeight.w600,
                                ).copyWith(
                                  decoration: task.done
                                      ? TextDecoration.lineThrough
                                      : TextDecoration.none,
                                  decorationColor: AlphaColors.mute,
                                ),
                          ),
                          Text(
                            [
                              priorityLabel(task.priority),
                              if (task.project != null &&
                                  task.project!.isNotEmpty)
                                task.project!,
                              if (task.lane.isNotEmpty) task.lane,
                              task.timeLabel,
                            ].join(' · '),
                            style: AlphaType.body(12, color: AlphaColors.mute),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Check extends StatelessWidget {
  const _Check({required this.done});

  final bool done;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: AlphaMotion.press,
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? AlphaColors.white : Colors.transparent,
        border: Border.all(color: AlphaColors.white),
      ),
      child: done
          ? const Icon(Icons.check, size: 14, color: AlphaColors.black)
          : null,
    );
  }
}
