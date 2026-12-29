import 'dart:io';

import 'package:alpha_wmt/data/tools/speed_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('speed and ping math', () {
    expect(megabitsPerSecond(1250000, const Duration(seconds: 1)), 10);
    expect(megabitsPerSecond(100, Duration.zero), 0);
    expect(median([30, 10, 20]), 20);
    expect(median([10, 20]), 15);
  });

  test('the last result is remembered', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await SpeedResult.load(), isNull);
    await SpeedResult(
      pingMs: 12,
      downloadMbps: 80,
      uploadMbps: 40,
      at: DateTime(2026, 12, 29),
    ).save();
    expect((await SpeedResult.load())!.downloadMbps, 80);
  });

  test('a full run measures every phase', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final chunk = List.filled(64 * 1024, 1);
    final seen = <String>{};
    server.listen((request) async {
      try {
        seen.add(request.headers.value('referer') ?? '');
        seen.add(request.headers.value('origin') ?? '');
        await request.drain<void>();
        final bytes = int.parse(request.uri.queryParameters['bytes'] ?? '0');
        if (bytes > 0) {
          for (var i = 0; i < 8; i++) {
            request.response.add(chunk);
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await request.response.close();
      } on Object {
        // The client hangs up when a phase ends.
      }
    });
    SpeedTest make() => SpeedTest(
      base: 'http://127.0.0.1:${server.port}',
      phaseLength: const Duration(milliseconds: 600),
      streams: 2,
    );
    final phases = <SpeedPhase>{};
    final result = await make().run((phase, _) => phases.add(phase));
    expect(phases, SpeedPhase.values.toSet());
    expect(result.downloadMbps, greaterThan(0));
    expect(result.uploadMbps, greaterThan(0));
    expect(seen, contains('http://127.0.0.1:${server.port}/'));
    expect(seen, contains('http://127.0.0.1:${server.port}'));

    final cancelled = make();
    await expectLater(
      cancelled.run((_, _) => cancelled.cancel()),
      throwsA(isA<SpeedTestCancelled>()),
    );
  });
}
