import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app_const.dart';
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

  bool get _desktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS;

  Uri? get _updateUri {
    switch (defaultTargetPlatform) {
      case TargetPlatform.windows:
      case TargetPlatform.macOS:
        return _httpUri(AppConst.softwareUpdateUrl);
      case TargetPlatform.iOS:
        return _ios;
      default:
        return _android;
    }
  }

  static Uri? _httpUri(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    return uri;
  }

  Future<void> _openStore() async {
    final store = _updateUri;
    if (store == null) return;
    try {
      await launchUrl(store, mode: LaunchMode.externalApplication);
    } on Object {
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = _desktop;
    return PopScope(
      canPop: false,
      child: Material(
        color: AlphaColors.black,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const BrandLogo(size: 54),
                    const SizedBox(height: 28),
                    Text(
                      'UPDATE',
                      style: AlphaType.mark(
                        11,
                        color: AlphaColors.mist,
                        tracking: 2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('Update', style: AlphaType.display(40)),
                    const SizedBox(height: 16),
                    Text(
                      desktop
                          ? 'This software version is no longer accepted. Download the latest version to continue.'
                          : 'This version is no longer accepted. Update to continue.',
                      style: AlphaType.body(16, color: AlphaColors.mist),
                    ),
                    if (desktop) ...[
                      const SizedBox(height: 18),
                      _VersionRow(
                        label: 'This software',
                        value: AppConst.installedSoftwareVersion,
                      ),
                      const SizedBox(height: 8),
                      _VersionRow(
                        label: 'Required',
                        value: AppConst.softwareVersion,
                      ),
                    ],
                    const SizedBox(height: 28),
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
                              desktop ? 'DOWNLOAD' : 'UPDATE',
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
        ),
      ),
    );
  }
}

class _VersionRow extends StatelessWidget {
  const _VersionRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(
        children: [
          Expanded(child: Text(label, style: AlphaType.body(15))),
          Text(value, style: AlphaType.body(15, weight: FontWeight.w700)),
        ],
      ),
    );
  }
}
