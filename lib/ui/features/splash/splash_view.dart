import 'package:material_ui/material_ui.dart';

import '../../core/alpha_theme.dart';
import '../../core/widgets/brand_logo.dart';

class SplashView extends StatefulWidget {
  const SplashView({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<SplashView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AlphaMotion.splash,
  );

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFinished();
      });
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final logo = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.04, 0.36, curve: Curves.easeOutCubic),
    );
    final rule = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.28, 0.5, curve: Curves.easeOutCubic),
    );
    final title = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.4, 0.64, curve: Curves.easeOut),
    );
    final subtitle = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.54, 0.74, curve: Curves.easeOut),
    );
    final exit = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.86, 1, curve: Curves.easeIn),
      ),
    );

    return FadeTransition(
      opacity: exit,
      child: Material(
        color: AlphaColors.black,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FadeTransition(
                  opacity: logo,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.86, end: 1).animate(logo),
                    child: const BrandLogo(size: 92),
                  ),
                ),
                const SizedBox(height: 28),
                AnimatedBuilder(
                  animation: rule,
                  builder: (context, _) {
                    return Opacity(
                      opacity: rule.value,
                      child: Container(
                        width: 72 * rule.value.clamp(0.05, 1),
                        height: 1,
                        color: AlphaColors.white,
                      ),
                    );
                  },
                ),
                const SizedBox(height: 22),
                FadeTransition(
                  opacity: title,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'THE ALPHA AGENCY',
                      style: AlphaType.mark(16, tracking: 3),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                FadeTransition(
                  opacity: subtitle,
                  child: Text(
                    'WORKFORCE',
                    style: AlphaType.mark(
                      11,
                      color: AlphaColors.mist,
                      tracking: 4,
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                FadeTransition(
                  opacity: subtitle,
                  child: Text(
                    'ATTAIN DIGITAL NIRVANA',
                    style: AlphaType.body(
                      11,
                      color: AlphaColors.mute,
                      tracking: 2.2,
                      weight: FontWeight.w600,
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
