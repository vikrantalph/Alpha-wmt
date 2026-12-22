import 'package:material_ui/material_ui.dart';

import '../../core/alpha_theme.dart';
import '../../core/widgets/brand_logo.dart';

class WelcomeView extends StatefulWidget {
  const WelcomeView({
    super.key,
    required this.firstName,
    required this.lastName,
    required this.onFinished,
  });

  final String firstName;
  final String lastName;
  final VoidCallback onFinished;

  @override
  State<WelcomeView> createState() => _WelcomeViewState();
}

class _WelcomeViewState extends State<WelcomeView> {
  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 1600), () {
      if (mounted) widget.onFinished();
    });
  }

  @override
  Widget build(BuildContext context) {
    final first = widget.firstName.trim();
    final last = widget.lastName.trim();
    return Material(
      color: AlphaColors.black,
      child: SafeArea(
        child: GestureDetector(
          onTap: widget.onFinished,
          behavior: HitTestBehavior.opaque,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandLogo(size: 64),
                  const SizedBox(height: 28),
                  Text(
                    'WELCOME',
                    style: AlphaType.mark(
                      12,
                      color: AlphaColors.mist,
                      tracking: 3,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (first.isNotEmpty)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        first,
                        textAlign: TextAlign.center,
                        style: AlphaType.display(52),
                      ),
                    ),
                  if (last.isNotEmpty)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        last,
                        textAlign: TextAlign.center,
                        style: AlphaType.display(52),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
