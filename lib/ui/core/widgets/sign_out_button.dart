import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../alpha_theme.dart';

/// Desktop sign-out. Phones keep the hidden floor reset.
class StudioSignOutButton extends StatelessWidget {
  const StudioSignOutButton({super.key, required this.onSignOut});

  final VoidCallback onSignOut;

  static bool get shown {
    final platform = defaultTargetPlatform;
    return platform == TargetPlatform.macOS ||
        platform == TargetPlatform.windows;
  }

  Future<void> _confirm(BuildContext context) async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: AlphaColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: AlphaColors.line),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AlphaColors.panel,
                    shape: BoxShape.circle,
                    border: Border.all(color: AlphaColors.line),
                  ),
                  child: const Icon(
                    Icons.logout,
                    size: 20,
                    color: AlphaColors.white,
                  ),
                ),
                const SizedBox(height: 16),
                Text('Log out', style: AlphaType.display(30)),
                const SizedBox(height: 8),
                Text(
                  'Leave this studio session on this computer? You will need your employee ID to sign in again.',
                  style: AlphaType.body(14, color: AlphaColors.mist),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: _DialogButton(
                        label: 'STAY',
                        onTap: () => Navigator.pop(context, false),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _DialogButton(
                        label: 'LOG OUT',
                        filled: true,
                        onTap: () => Navigator.pop(context, true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (leave == true) onSignOut();
  }

  @override
  Widget build(BuildContext context) {
    if (!shown) return const SizedBox.shrink();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _confirm(context),
        borderRadius: BorderRadius.circular(24),
        child: Ink(
          decoration: alphaPanel(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                const Icon(Icons.logout, size: 18, color: AlphaColors.mist),
                const SizedBox(width: 12),
                Text(
                  'Log out',
                  style: AlphaType.body(15, color: AlphaColors.white),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DialogButton extends StatelessWidget {
  const _DialogButton({
    required this.label,
    required this.onTap,
    this.filled = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? AlphaColors.white : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: filled ? AlphaColors.white : AlphaColors.line),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: AlphaType.mark(
              12,
              color: filled ? AlphaColors.black : AlphaColors.white,
              tracking: 1.4,
            ),
          ),
        ),
      ),
    );
  }
}
