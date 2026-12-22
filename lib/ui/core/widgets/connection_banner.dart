import 'package:material_ui/material_ui.dart';

import '../../../data/connection/connection_status.dart';
import '../alpha_theme.dart';

/// Shows a connection notice above every screen, including sign-in.
class ConnectionBanner extends StatefulWidget {
  const ConnectionBanner({super.key, required this.child});

  final Widget child;

  @override
  State<ConnectionBanner> createState() => _ConnectionBannerState();
}

class _ConnectionBannerState extends State<ConnectionBanner> {
  final _status = ConnectionStatus.instance;

  @override
  void initState() {
    super.initState();
    _status.start();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _status,
      builder: (context, _) {
        final offline = !_status.online;
        final restored = _status.online && _status.restored;
        final visible = offline || restored;
        return Column(
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              alignment: Alignment.topCenter,
              child: visible
                  ? Material(
                      color: offline
                          ? const Color(0xFF3A2A12)
                          : const Color(0xFF12331F),
                      child: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9,
                          ),
                          child: Row(
                            children: [
                              if (offline)
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFFFFC46B),
                                  ),
                                )
                              else
                                const Icon(
                                  Icons.check_circle_outline,
                                  size: 16,
                                  color: Color(0xFF7DDB9A),
                                ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  offline
                                      ? 'No connection. Trying to reconnect… Saved content is still available.'
                                      : 'Connected again.',
                                  style: AlphaType.body(
                                    13,
                                    color: AlphaColors.white,
                                    weight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (offline)
                                const Icon(
                                  Icons.cloud_off_outlined,
                                  size: 16,
                                  color: Color(0xFFFFC46B),
                                ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: visible,
                child: widget.child,
              ),
            ),
          ],
        );
      },
    );
  }
}
