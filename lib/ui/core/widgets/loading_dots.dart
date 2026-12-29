import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../alpha_theme.dart';

/// Three dots that rise one after another while something loads.
class LoadingDots extends StatefulWidget {
  const LoadingDots({
    super.key,
    this.size = 8,
    this.color = AlphaColors.white,
    this.label = 'Loading',
  });

  final double size;
  final Color color;

  /// Read out by screen readers.
  final String label;

  @override
  State<LoadingDots> createState() => _LoadingDotsState();
}

class _LoadingDotsState extends State<LoadingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 0 at rest and 1 at the top of this dot's hop.
  double _lift(int index) {
    final t = (_controller.value - index * 0.16) % 1.0;
    return t < 0.5 ? math.sin(t / 0.5 * math.pi) : 0;
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final hop = size * 0.6;
    return Semantics(
      label: widget.label,
      child: RepaintBoundary(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: hop),
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) => Row(
              mainAxisSize: MainAxisSize.min,
              spacing: size * 0.6,
              children: [
                for (var i = 0; i < 3; i++)
                  Transform.translate(
                    offset: Offset(0, -hop * _lift(i)),
                    child: Container(
                      width: size,
                      height: size,
                      decoration: BoxDecoration(
                        color: widget.color.withValues(
                          alpha: 0.35 + 0.65 * _lift(i),
                        ),
                        shape: BoxShape.circle,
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

/// [LoadingDots] in a reply bubble, shown while the AI writes.
class TypingBubble extends StatelessWidget {
  const TypingBubble({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 9),
        decoration: BoxDecoration(
          color: AlphaColors.panel,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AlphaColors.line),
        ),
        child: LoadingDots(label: label),
      ),
    );
  }
}
