import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../core/alpha_theme.dart';

/// Animated equalizer bars that move while music plays and rest when paused.
class SoundWave extends StatefulWidget {
  const SoundWave({
    super.key,
    required this.playing,
    this.width = 24,
    this.height = 22,
    this.bars = 5,
    this.color = AlphaColors.white,
    this.level = 1,
  });

  final bool playing;
  final double width;
  final double height;
  final int bars;
  final Color color;

  /// How tall the bars get, from 0 to 1.
  final double level;

  @override
  State<SoundWave> createState() => _SoundWaveState();
}

class _SoundWaveState extends State<SoundWave> {
  // A slow timer costs less than a full-rate ticker on an always-on bar.
  static const _step = Duration(milliseconds: 50);
  final _clock = ValueNotifier<(double, double)>((0, 0));
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(SoundWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _timer?.cancel();
      _timer = null;
      _clock.value = (1, widget.playing ? 1 : 0);
      return;
    }
    if (_timer == null && (widget.playing || _clock.value.$2 > 0)) {
      _timer = Timer.periodic(_step, (_) => _tick());
    }
  }

  void _tick() {
    final (time, energy) = _clock.value;
    final next = (energy + (widget.playing ? 0.15 : -0.15)).clamp(0.0, 1.0);
    _clock.value = (time + _step.inMilliseconds / 1000, next);
    if (next == 0 && !widget.playing) {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: Size(widget.width, widget.height),
        painter: _WavePainter(
          clock: _clock,
          bars: widget.bars,
          color: widget.color,
          level: widget.level,
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.clock,
    required this.bars,
    required this.color,
    required this.level,
  }) : super(repaint: clock);

  final ValueNotifier<(double, double)> clock;
  final int bars;
  final Color color;
  final double level;

  @override
  void paint(Canvas canvas, Size size) {
    final (time, energy) = clock.value;
    final slot = size.width / bars;
    final thick = min(slot * 0.6, 5.0);
    final paint = Paint()
      ..color = color
      ..strokeWidth = thick
      ..strokeCap = StrokeCap.round;
    final room = max(0.0, size.height - thick);
    final gain = 0.35 + 0.65 * level.clamp(0.0, 1.0);
    for (var i = 0; i < bars; i++) {
      final x = slot * (i + 0.5);
      final a = sin(time * (5 + (i * 7 % 5)) + i * 1.7);
      final b = sin(time * (2.3 + (i * 3 % 4) * 0.6) + i * 0.9);
      final wave = 0.2 + 0.8 * ((a * 0.6 + b * 0.4) + 1) / 2;
      final shape = bars > 6 ? 0.45 + 0.55 * sin(pi * (i + 0.5) / bars) : 1.0;
      final half = room * wave * shape * gain * energy / 2;
      final mid = size.height / 2;
      canvas.drawLine(Offset(x, mid - half), Offset(x, mid + half), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter oldDelegate) =>
      oldDelegate.bars != bars ||
      oldDelegate.color != color ||
      oldDelegate.level != level;
}
