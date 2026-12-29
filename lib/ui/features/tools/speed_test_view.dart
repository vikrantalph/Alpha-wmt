import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../../data/tools/speed_test.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import 'tools_widgets.dart';

class SpeedTestView extends StatefulWidget {
  const SpeedTestView({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  State<SpeedTestView> createState() => _SpeedTestViewState();
}

class _SpeedTestViewState extends State<SpeedTestView> {
  SpeedTest? _test;
  SpeedPhase? _phase;
  final Map<SpeedPhase, double> _readings = {};
  SpeedResult? _last;
  String? _error;

  @override
  void initState() {
    super.initState();
    SpeedResult.load().then((result) {
      if (mounted && result != null && _test == null && _last == null) {
        setState(() => _show(result));
      }
    });
  }

  @override
  void dispose() {
    _test?.cancel();
    super.dispose();
  }

  void _show(SpeedResult result) {
    _last = result;
    _readings
      ..[SpeedPhase.ping] = result.pingMs
      ..[SpeedPhase.download] = result.downloadMbps
      ..[SpeedPhase.upload] = result.uploadMbps;
  }

  Future<void> _start() async {
    final test = SpeedTest();
    setState(() {
      _test = test;
      _phase = SpeedPhase.ping;
      _readings.clear();
      _error = null;
    });
    try {
      final result = await test.run((phase, value) {
        if (!mounted || _test != test) return;
        setState(() {
          _phase = phase;
          _readings[phase] = value;
        });
      });
      await result.save();
      if (mounted) setState(() => _show(result));
    } on SpeedTestCancelled {
      if (mounted) setState(_restore);
    } on Object catch (error) {
      debugPrint('Speed test failed: $error');
      if (mounted) {
        setState(() {
          _restore();
          _error = 'The speed test could not finish. Check your internet connection and try again.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _test = null;
          _phase = null;
        });
      }
    }
  }

  void _restore() {
    _readings.clear();
    final last = _last;
    if (last != null) _show(last);
  }

  String _format(SpeedPhase phase) {
    final value = _readings[phase];
    if (value == null) return '–';
    return value.toStringAsFixed(
      phase == SpeedPhase.ping || value >= 100 ? 0 : 1,
    );
  }

  String _when(DateTime at) {
    final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
    final minute = at.minute.toString().padLeft(2, '0');
    return '${at.day} ${monthShort(at)}, $hour:$minute ${at.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    final running = _test != null;
    final shown = _phase ?? SpeedPhase.download;
    final value = _readings[shown] ?? 0;
    final ping = shown == SpeedPhase.ping;
    final label = switch (_phase) {
      SpeedPhase.ping => 'MEASURING PING',
      SpeedPhase.download => 'MEASURING DOWNLOAD',
      SpeedPhase.upload => 'MEASURING UPLOAD',
      null => 'DOWNLOAD',
    };
    // A log scale keeps both slow and fast connections readable.
    final fill = ping || value <= 0
        ? 0.0
        : (log(value + 1) / log(1001)).clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToolHeader(
          title: 'Check net speed',
          subtitle: 'Tested against Cloudflare servers.',
          onBack: widget.onBack,
        ),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 240,
                    height: 240,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CircularProgressIndicator(
                          value: running && (ping || value <= 0) ? null : fill,
                          strokeWidth: 10,
                          strokeCap: StrokeCap.round,
                          color: AlphaColors.white,
                          backgroundColor: AlphaColors.line,
                        ),
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(_format(shown), style: AlphaType.figures(54)),
                            const SizedBox(height: 6),
                            Text(
                              ping ? 'ms' : 'Mbps',
                              style: AlphaType.body(
                                15,
                                color: AlphaColors.mist,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              label,
                              style: AlphaType.mark(
                                10,
                                color: AlphaColors.mute,
                                tracking: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      _stat(SpeedPhase.ping, 'PING', 'ms', Icons.network_ping),
                      _stat(
                        SpeedPhase.download,
                        'DOWNLOAD',
                        'Mbps',
                        Icons.south,
                      ),
                      _stat(SpeedPhase.upload, 'UPLOAD', 'Mbps', Icons.north),
                    ],
                  ),
                  const SizedBox(height: 28),
                  running
                      ? ToolButton(
                          label: 'Cancel',
                          icon: Icons.close,
                          primary: false,
                          onTap: _test!.cancel,
                        )
                      : ToolButton(
                          label: _last == null ? 'Start' : 'Test again',
                          icon: Icons.play_arrow,
                          onTap: _start,
                        ),
                  const SizedBox(height: 14),
                  if (_error != null)
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: AlphaType.body(13, color: AlphaColors.warning),
                    )
                  else if (!running && _last != null)
                    Text(
                      'Last tested ${_when(_last!.at)}',
                      style: AlphaType.body(12, color: AlphaColors.mute),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _stat(SpeedPhase phase, String label, String unit, IconData icon) {
    return Container(
      width: 180,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: _phase == phase ? AlphaColors.white : AlphaColors.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: AlphaColors.mute),
              const SizedBox(width: 6),
              Text(
                label,
                style: AlphaType.mark(
                  10,
                  color: AlphaColors.mute,
                  tracking: 1.2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '${_format(phase)} $unit',
            style: AlphaType.body(20, weight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
