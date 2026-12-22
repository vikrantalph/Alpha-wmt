import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/alpha_theme.dart';
import '../../core/widgets/brand_logo.dart';

class ForceUpdateView extends StatelessWidget {
  const ForceUpdateView({super.key});

  static final _android = Uri.parse(
    'https://play.google.com/store/apps/details?id=com.thealphagency.wmt',
  );
  static final _ios = Uri.parse(
    'https://apps.apple.com/us/app/the-alpha-agency/id6842856976',
  );

  Future<void> _openStore() async {
    final store = switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => _ios,
      _ => _android,
    };
    try {
      await launchUrl(store, mode: LaunchMode.externalApplication);
    } on Object {
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Material(
        color: AlphaColors.black,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const BrandLogo(size: 72),
                const Spacer(),
                Text(
                  'UPDATE',
                  style: AlphaType.mark(
                    11,
                    color: AlphaColors.mist,
                    tracking: 2,
                  ),
                ),
                const SizedBox(height: 8),
                Text('Update', style: AlphaType.display(56)),
                const SizedBox(height: 16),
                Text(
                  'This version is no longer accepted. Update to continue.',
                  style: AlphaType.body(16, color: AlphaColors.mist),
                ),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  child: Material(
                    color: AlphaColors.white,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: _openStore,
                      borderRadius: BorderRadius.circular(16),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Text(
                          'UPDATE',
                          textAlign: TextAlign.center,
                          style: AlphaType.mark(
                            12,
                            color: AlphaColors.black,
                            tracking: 1.4,
                          ),
                        ),
                      ),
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
