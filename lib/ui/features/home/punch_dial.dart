import 'dart:async';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../data/firestore/office_directory.dart';
import '../../../data/location/studio_location.dart';
import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../core/widgets/brand_logo.dart';
import '../../core/widgets/sheets.dart';
import '../../session/session_controller.dart';

class PunchDial extends StatefulWidget {
  const PunchDial({super.key, this.maxSize = 320});

  /// Largest side of the dial. Team leads use a smaller one.
  final double maxSize;

  @override
  State<PunchDial> createState() => _PunchDialState();
}

class _PunchDialState extends State<PunchDial> with TickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 28),
  )..repeat();

  late final AnimationController _burst = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 740),
  );

  late final Timer _clock;
  bool _pressed = false;
  bool _locating = false;
  bool _handling = false;
  DateTime? _ignoreTapsUntil;
  String? _cover;
  DateTime? _coverChecked;
  Future<void>? _coverTask;
  OverlayEntry? _loading;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final session = SessionScope.of(context);
      if (session.isOnFloor) {
        session.onSecond();
      } else {
        _readCover();
        setState(() {});
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readCover(force: true);
    });
  }

  Future<void> _readCover({bool force = false}) {
    final now = DateTime.now();
    final checked = _coverChecked;
    final pending = _coverTask;
    if (!force &&
        checked != null &&
        now.difference(checked) < const Duration(seconds: 45)) {
      return pending ?? Future<void>.value();
    }
    if (!force && pending != null) return pending;
    final id = SessionScope.of(context).account?.employeeId;
    if (id == null || id.isEmpty) return Future<void>.value();
    _coverChecked = now;
    final task = _loadCover(id, now);
    _coverTask = task;
    return task.whenComplete(() {
      if (identical(_coverTask, task)) _coverTask = null;
    });
  }

  Future<void> _loadCover(String employeeId, DateTime day) async {
    final kind = await OfficeDirectory.coverOn(employeeId, day);
    if (!mounted || kind == _cover) return;
    setState(() => _cover = kind);
  }

  Future<void> _showLocationWarning(LocationGate gate) {
    final warning = gate.message;
    if (warning == null) return Future.value();
    return showDialog<void>(
      context: context,
      barrierDismissible: !gate.mocked,
      builder: (context) => _LocationWarning(
        message: warning,
        hard: gate.mocked,
        prompt: gate.prompt,
      ),
    );
  }

  @override
  void dispose() {
    _hideLoading();
    _clock.cancel();
    _spin.dispose();
    _burst.dispose();
    super.dispose();
  }

  void _setLocating(bool value, {bool punchingIn = false}) {
    if (!mounted) {
      _hideLoading();
      return;
    }
    if (_locating != value) setState(() => _locating = value);
    if (value) {
      _showLoading(punchingIn);
    } else {
      _hideLoading();
    }
  }

  void _showLoading(bool punchingIn) {
    _hideLoading();
    final entry = OverlayEntry(
      builder: (context) => _PunchLoading(punchingIn: punchingIn),
    );
    _loading = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  void _hideLoading() {
    _loading?.remove();
    _loading = null;
  }

  Future<void> _onPunch() async {
    if (_locating || _handling) return;
    final until = _ignoreTapsUntil;
    if (until != null && DateTime.now().isBefore(until)) return;
    // Lock and show loading on this tap, before any location or network wait.
    _handling = true;
    final punchingIn = !SessionScope.of(context).isOnFloor;
    setState(() {});
    _setLocating(true, punchingIn: punchingIn);
    var punchedIn = false;
    try {
      punchedIn = await _punch(punchingIn: punchingIn);
    } finally {
      _handling = false;
      if (punchedIn) {
        _ignoreTapsUntil = DateTime.now().add(
          const Duration(milliseconds: 800),
        );
      }
      if (_locating) _setLocating(false);
      _hideLoading();
      if (mounted) setState(() {});
    }
  }

  Future<bool> _punch({required bool punchingIn}) async {
    final session = SessionScope.of(context);
    if (punchingIn && session.isOnFloor) return false;
    if (!punchingIn && !session.isOnFloor && session.pendingMissed == null) {
      return false;
    }
    if (punchingIn && !session.canPunchInHere) {
      _setLocating(false);
      _showPunchFailure(SessionController.desktopPunchInMessage);
      return false;
    }
    if (punchingIn) {
      final blocked = await session.blockIfMockLocation();
      if (!mounted) return false;
      if (blocked != null) {
        _setLocating(false);
        await _showLocationWarning(
          LocationGate(mocked: true, message: blocked),
        );
        return false;
      }
      await _readCover(force: true);
      if (!mounted) return false;
      final cover = punchCoverMessage(_cover);
      if (cover != null) {
        _setLocating(false);
        _showPunchFailure(cover);
        return false;
      }
    }
    if (!punchingIn && session.pendingMissed != null) {
      _setLocating(true, punchingIn: false);
      final failure = await session.closePendingPunchOut();
      if (!mounted) return false;
      _setLocating(false);
      if (failure != null) {
        _showPunchFailure(failure);
        return false;
      }
      HapticFeedback.mediumImpact();
      return false;
    }
    _PunchOutAnswer? leaving;
    if (!punchingIn) {
      _setLocating(false);
      final pending = SessionScope.of(context).pendingToday;
      leaving = await showModalBottomSheet<_PunchOutAnswer>(
        context: context,
        backgroundColor: AlphaColors.panel,
        isScrollControlled: true,
        useSafeArea: true,
        isDismissible: false,
        enableDrag: false,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          side: BorderSide(color: AlphaColors.line),
        ),
        builder: (context) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: _PunchOutWarning(at: DateTime.now(), pending: pending),
          );
        },
      );
      if (leaving == null || !mounted) return false;
    }
    if (!punchingIn) {
      _setLocating(true, punchingIn: false);
      final failure = await SessionScope.of(context).punchOut(
        1,
        pendingReason: leaving?.reason,
        moveNextDay: leaving?.moveNextDay ?? false,
      );
      if (!mounted) return false;
      _setLocating(false);
      if (failure != null) {
        _showPunchFailure(failure);
        return false;
      }
      HapticFeedback.mediumImpact();
      return false;
    }
    _setLocating(true, punchingIn: true);
    final gate = await SessionScope.of(context).gatePunch(punchingIn: true);
    if (!mounted) return false;
    if (gate.message != null || gate.meters == null) {
      _setLocating(false);
      await _showLocationWarning(
        gate.message == null
            ? const LocationGate(message: 'Could not read your location.')
            : gate,
      );
      return false;
    }
    if (SessionScope.of(context).isOnFloor) return true;
    final failure = await SessionScope.of(context).punchIn(gate.meters!);
    if (!mounted) return false;
    _setLocating(false);
    if (failure != null) {
      _showPunchFailure(failure);
      return SessionScope.of(context).isOnFloor;
    }
    HapticFeedback.lightImpact();
    _burst.forward(from: 0);
    return true;
  }

  void _showPunchFailure(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(message, style: AlphaType.body(14)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final now = DateTime.now();
    final onFloor = session.isOnFloor;
    final progress = (session.todayWorked.inMinutes / (8 * 60)).clamp(0.0, 1.0);

    final message = punchCoverMessage(_cover);
    return LayoutBuilder(
      builder: (context, constraints) {
        final screen = MediaQuery.sizeOf(context).width;
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : screen;
        final maxHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : maxWidth;
        const banner = 64.0;
        final room = message == null
            ? maxHeight
            : math.max(96.0, maxHeight - banner);
        final cap = widget.maxSize;
        final side = math.min(maxWidth, room);
        final dial = math.min(side, cap).clamp(96.0, cap);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 0, 28, 12),
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: AlphaType.body(
                    16,
                    weight: FontWeight.w700,
                    color: const Color(0xFF3DDC84),
                  ),
                ),
              ),
            _dial(
              now: now,
              onFloor: onFloor,
              covered: !onFloor && message != null,
              progress: progress,
              dial: dial,
            ),
          ],
        );
      },
    );
  }

  Widget _dial({
    required DateTime now,
    required bool onFloor,
    required bool covered,
    required double progress,
    required double dial,
  }) {
    final action = onFloor
        ? 'PUNCH OUT'
        : switch (_cover) {
            'leave' => 'ON LEAVE',
            'wfh' => 'WORK FROM HOME',
            _ => 'PUNCH IN',
          };
    final busy = _handling || _locating;
    return GestureDetector(
      onTapDown: busy ? null : (_) => setState(() => _pressed = true),
      onTapCancel: busy ? null : () => setState(() => _pressed = false),
      onTapUp: busy ? null : (_) => setState(() => _pressed = false),
      onTap: busy ? null : _onPunch,
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1,
        duration: AlphaMotion.press,
        curve: Curves.easeOutCubic,
        child: Semantics(
          button: true,
          label: onFloor
              ? 'Punch out'
              : _cover == 'leave'
              ? 'On leave'
              : _cover == 'wfh'
              ? 'Work from home'
              : 'Punch in',
          child: SizedBox(
            width: dial,
            height: dial,
            child: AnimatedBuilder(
              animation: Listenable.merge([_spin, _burst]),
              builder: (context, child) {
                return CustomPaint(
                  painter: _DialPainter(
                    spin: _spin.value,
                    burst: _burst.value,
                    progress: progress,
                    active: onFloor,
                  ),
                  child: child,
                );
              },
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(dial * 0.14),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const BrandLogo(size: 28),
                        const SizedBox(height: 10),
                        Text(
                          formatClock(now),
                          style: AlphaType.body(
                            30,
                            weight: FontWeight.w600,
                            height: 1,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          formatPeriod(now),
                          style: AlphaType.mark(
                            10,
                            color: AlphaColors.mist,
                            tracking: 3,
                          ),
                        ),
                        const SizedBox(height: 16),
                        AnimatedSwitcher(
                          duration: AlphaMotion.fade,
                          child: Text(
                            action,
                            key: ValueKey(action),
                            textAlign: TextAlign.center,
                            style: AlphaType.mark(
                              covered ? 11 : 12,
                              color: covered
                                  ? const Color(0xFF3DDC84)
                                  : AlphaColors.white,
                              tracking: covered ? 1.1 : 2.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PunchOutAnswer {
  const _PunchOutAnswer({this.reason, this.moveNextDay = false});

  final String? reason;
  final bool moveNextDay;
}

class _PunchOutWarning extends StatefulWidget {
  const _PunchOutWarning({required this.at, required this.pending});

  final DateTime at;
  final List<WorkTask> pending;

  @override
  State<_PunchOutWarning> createState() => _PunchOutWarningState();
}

class _PunchOutWarningState extends State<_PunchOutWarning> {
  final _reason = TextEditingController();
  bool _moveNextDay = false;
  bool _canLeave = false;
  bool _sent = false;

  @override
  void initState() {
    super.initState();
    _reason.addListener(_onReason);
  }

  void _onReason() {
    final ready = _reason.text.trim().isNotEmpty;
    if (ready == _canLeave) return;
    setState(() => _canLeave = ready);
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool get _ready => widget.pending.isEmpty || _canLeave;

  void _confirm() {
    if (_sent || !_ready) return;
    _sent = true;
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(
      _PunchOutAnswer(
        reason: widget.pending.isEmpty ? null : _reason.text.trim(),
        moveNextDay: widget.pending.isNotEmpty && _moveNextDay,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = widget.pending;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text('Punch out', style: AlphaType.display(36)),
          const SizedBox(height: 8),
          Text(
            'You are about to punch out at ${formatHm(widget.at)}.',
            style: AlphaType.body(15, color: AlphaColors.mist),
          ),
          if (pending.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              'STILL OPEN',
              style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
            ),
            const SizedBox(height: 8),
            for (final task in pending)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  task.title,
                  style: AlphaType.body(14, weight: FontWeight.w600),
                ),
              ),
            const SizedBox(height: 10),
            TextField(
              controller: _reason,
              minLines: 2,
              maxLines: 4,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.newline,
              style: AlphaType.body(15),
              decoration: const InputDecoration(
                hintText: 'Why are these still pending?',
                isDense: true,
              ),
            ),
            const SizedBox(height: 4),
            InkWell(
              onTap: () => setState(() => _moveNextDay = !_moveNextDay),
              child: Row(
                children: [
                  Checkbox(
                    value: _moveNextDay,
                    onChanged: (value) =>
                        setState(() => _moveNextDay = value ?? false),
                    activeColor: AlphaColors.white,
                    checkColor: AlphaColors.black,
                    side: const BorderSide(color: AlphaColors.white),
                  ),
                  Expanded(
                    child: Text('Move to next day', style: AlphaType.body(15)),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _SheetButton(
                  label: 'Cancel',
                  filled: false,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) => _confirm(),
                  child: _SheetButton(
                    label: 'Punch out',
                    filled: _ready,
                    onPressed: _ready ? _confirm : null,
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

class _PunchLoading extends StatelessWidget {
  const _PunchLoading({required this.punchingIn});

  final bool punchingIn;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return Positioned.fill(
      child: Stack(
        children: [
          const ModalBarrier(dismissible: false, color: Color(0xC0000000)),
          Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: math.min(width - 48, 280)),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AlphaColors.ink,
                  borderRadius: BorderRadius.circular(24),
                  border: const Border.fromBorderSide(
                    BorderSide(color: AlphaColors.line),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(36, 28, 36, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: AlphaColors.white,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        punchingIn ? 'PUNCH IN' : 'PUNCH OUT',
                        style: AlphaType.mark(12, tracking: 2.4),
                      ),
                    ],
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

class _LocationWarning extends StatelessWidget {
  const _LocationWarning({
    required this.message,
    this.hard = false,
    this.prompt,
  });

  final String message;
  final bool hard;
  final LocationPrompt? prompt;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: hard ? AlphaColors.warning : AlphaColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              hard ? 'MOCK LOCATION' : 'LOCATION',
              style: AlphaType.mark(
                12,
                color: hard ? AlphaColors.warning : AlphaColors.white,
                tracking: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            Text(message, style: AlphaType.body(15)),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () async {
                  final where = prompt;
                  Navigator.of(context).pop();
                  if (where == LocationPrompt.device) {
                    await Geolocator.openLocationSettings();
                  } else if (where == LocationPrompt.app) {
                    await Geolocator.openAppSettings();
                  }
                },
                child: Text(
                  prompt == null ? 'OK' : 'ALLOW',
                  style: AlphaType.mark(13, tracking: 1.2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PunchOutChoice {
  const _PunchOutChoice({required this.note, this.pendingReason});

  final String note;
  final String? pendingReason;
}

class _LeaveSheet extends StatefulWidget {
  const _LeaveSheet({required this.worked, required this.pending});

  final String worked;
  final List<WorkTask> pending;

  @override
  State<_LeaveSheet> createState() => _LeaveSheetState();
}

class _LeaveSheetState extends State<_LeaveSheet> {
  static const _notes = ['Next day', 'Working from home', 'Pause'];
  final _reason = TextEditingController();
  String? _note;

  @override
  void initState() {
    super.initState();
    _reason.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool get _ready {
    if (_note == null) return false;
    if (widget.pending.isEmpty) return true;
    return _reason.text.trim().isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text('Leave the floor?', style: AlphaType.display(36)),
          const SizedBox(height: 8),
          Text(
            'You have been in for ${widget.worked} today.',
            style: AlphaType.body(15, color: AlphaColors.mist),
          ),
          const SizedBox(height: 18),
          Text(
            'WHERE NEXT',
            style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final note in _notes)
                _NoteChip(
                  label: note,
                  selected: _note == note,
                  onTap: () => setState(() => _note = note),
                ),
            ],
          ),
          if (widget.pending.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              'STILL OPEN',
              style: AlphaType.mark(10, color: AlphaColors.mist, tracking: 1.4),
            ),
            const SizedBox(height: 8),
            for (final task in widget.pending)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  task.title,
                  style: AlphaType.body(14, weight: FontWeight.w600),
                ),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _reason,
              minLines: 3,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              style: AlphaType.body(15),
              decoration: const InputDecoration(
                hintText: 'Why are these still pending?',
              ),
            ),
          ],
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: _SheetButton(
                  label: 'Stay',
                  filled: false,
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SheetButton(
                  label: 'Punch out',
                  filled: _ready,
                  onPressed: _ready
                      ? () => Navigator.pop(
                          context,
                          _PunchOutChoice(
                            note: _note!,
                            pendingReason: widget.pending.isEmpty
                                ? null
                                : _reason.text.trim(),
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NoteChip extends StatelessWidget {
  const _NoteChip({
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

class _SheetButton extends StatelessWidget {
  const _SheetButton({
    required this.label,
    required this.filled,
    required this.onPressed,
  });

  final String label;
  final bool filled;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? AlphaColors.white : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AlphaColors.white),
      ),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(
            label.toUpperCase(),
            textAlign: TextAlign.center,
            style: AlphaType.mark(
              11,
              color: filled ? AlphaColors.black : AlphaColors.white,
              tracking: 1.6,
            ),
          ),
        ),
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  const _DialPainter({
    required this.spin,
    required this.burst,
    required this.progress,
    required this.active,
  });

  final double spin;
  final double burst;
  final double progress;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 12;

    final disc = Paint()
      ..color = active ? const Color(0xFF121212) : AlphaColors.ink;
    canvas.drawCircle(center, radius - 18, disc);

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = active ? AlphaColors.white : AlphaColors.ghost;
    canvas.drawCircle(center, radius, ring);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(spin * math.pi * 2);
    final tick = Paint()..strokeCap = StrokeCap.round;
    for (var index = 0; index < 48; index++) {
      final angle = (index / 48) * math.pi * 2;
      final major = index % 6 == 0;
      tick
        ..color = major ? AlphaColors.white : const Color(0xFF4A4A4A)
        ..strokeWidth = major ? 1.6 : 1;
      final inner = radius - (major ? 12 : 7);
      canvas.drawLine(
        Offset(math.cos(angle), math.sin(angle)) * inner,
        Offset(math.cos(angle), math.sin(angle)) * (radius - 2),
        tick,
      );
    }
    canvas.restore();

    if (active && progress > 0) {
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..color = AlphaColors.white;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius + 8),
        -math.pi / 2,
        math.pi * 2 * progress,
        false,
        arc,
      );
    }

    if (burst > 0 && burst < 1) {
      final fade = (1 - burst).clamp(0.0, 1.0);
      final burstPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = AlphaColors.white.withValues(alpha: fade);
      canvas.drawCircle(center, radius + 10 + (42 * burst), burstPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _DialPainter oldDelegate) {
    return oldDelegate.spin != spin ||
        oldDelegate.burst != burst ||
        oldDelegate.progress != progress ||
        oldDelegate.active != active;
  }
}
