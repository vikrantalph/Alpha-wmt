import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

enum SpeedPhase { ping, download, upload }

class SpeedResult {
  const SpeedResult({
    required this.pingMs,
    required this.downloadMbps,
    required this.uploadMbps,
    required this.at,
  });

  final double pingMs;
  final double downloadMbps;
  final double uploadMbps;
  final DateTime at;

  static const _key = 'speed_test_last';

  static Future<SpeedResult?> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return null;
      final map = jsonDecode(raw) as Map;
      return SpeedResult(
        pingMs: (map['ping'] as num).toDouble(),
        downloadMbps: (map['down'] as num).toDouble(),
        uploadMbps: (map['up'] as num).toDouble(),
        at: DateTime.parse(map['at'] as String),
      );
    } on Object {
      return null;
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        'ping': pingMs,
        'down': downloadMbps,
        'up': uploadMbps,
        'at': at.toIso8601String(),
      }),
    );
  }
}

/// Megabits per second for [bytes] moved in [elapsed].
double megabitsPerSecond(int bytes, Duration elapsed) {
  if (bytes <= 0 || elapsed.inMicroseconds <= 0) return 0;
  return bytes * 8 / elapsed.inMicroseconds;
}

double median(List<double> values) {
  if (values.isEmpty) return 0;
  final sorted = [...values]..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

class SpeedTestCancelled implements Exception {
  const SpeedTestCancelled();
}

/// Measures ping, download, and upload against Cloudflare's speed servers.
class SpeedTest {
  SpeedTest({
    this.base = 'https://speed.cloudflare.com',
    this.phaseLength = const Duration(seconds: 8),
    this.streams = 4,
  });

  final String base;
  final Duration phaseLength;
  final int streams;

  HttpClient? _client;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  void _check() {
    if (_cancelled) throw const SpeedTestCancelled();
  }

  HttpClient _open() {
    _check();
    return _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..autoUncompress = false;
  }

  Uri _down(int bytes) => Uri.parse('$base/__down?bytes=$bytes');

  /// Cloudflare treats large downloads without these as anonymous traffic
  /// and answers 429.
  void _identify(HttpClientRequest request) {
    request.headers.set(HttpHeaders.refererHeader, '$base/');
    request.headers.set('Origin', base);
  }

  Future<HttpClientRequest> _get(HttpClient client, Uri url) async {
    final request = await client.getUrl(url);
    _identify(request);
    return request;
  }

  Future<HttpClientRequest> _post(HttpClient client, Uri url) async {
    final request = await client.postUrl(url);
    _identify(request);
    return request;
  }

  Future<SpeedResult> run(
    void Function(SpeedPhase phase, double value) onReading,
  ) async {
    try {
      final ping = await _ping((value) => onReading(SpeedPhase.ping, value));
      final down = await _measure(
        _download,
        (value) => onReading(SpeedPhase.download, value),
      );
      final up = await _measure(
        _upload,
        (value) => onReading(SpeedPhase.upload, value),
        countWhole: true,
      );
      return SpeedResult(
        pingMs: ping,
        downloadMbps: down,
        uploadMbps: up,
        at: DateTime.now(),
      );
    } on Object {
      _check();
      rethrow;
    } finally {
      _client?.close(force: true);
      _client = null;
    }
  }

  Future<double> _ping(void Function(double) report) async {
    final client = _open();
    final samples = <double>[];
    // The first request opens the connection and is left out.
    for (var i = 0; i < 7; i++) {
      final watch = Stopwatch()..start();
      final request = await _get(client, _down(0));
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      final ms = watch.elapsedMicroseconds / 1000;
      await response.drain<void>();
      if (response.statusCode != 200) {
        throw HttpException('Speed server answered ${response.statusCode}');
      }
      if (i == 0) continue;
      samples.add(ms);
      report(median(samples));
    }
    client.close(force: true);
    return median(samples);
  }

  Future<double> _measure(
    Future<void> Function(HttpClient client, _Meter meter) worker,
    void Function(double) report, {
    bool countWhole = false,
  }) async {
    final client = _open();
    final meter = _Meter();
    Object? failure;
    // Skip the ramp-up at the start of a download.
    final warmup = countWhole ? Duration.zero : phaseLength ~/ 6;
    final done = Completer<void>();
    final ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      meter.tick(warmup);
      final speed = meter.speed;
      if (speed > 0) report(speed);
      if (meter.watch.elapsed >= phaseLength && !done.isCompleted) {
        if (meter.bytes > 0 || meter.watch.elapsed >= phaseLength * 3) {
          done.complete();
        }
      }
    });
    var running = streams;
    for (var i = 0; i < streams; i++) {
      unawaited(
        worker(client, meter)
            .catchError((Object error) {
              failure ??= error;
            })
            .whenComplete(() {
              if (--running == 0 && !done.isCompleted) done.complete();
            }),
      );
    }
    await done.future;
    ticker.cancel();
    meter.stopped = true;
    final speed = meter.speed;
    client.close(force: true);
    _check();
    if (speed <= 0) {
      throw failure ?? const HttpException('No data was transferred');
    }
    report(speed);
    return speed;
  }

  Future<void> _download(HttpClient client, _Meter meter) async {
    while (!meter.stopped) {
      final request = await _get(client, _down(25000000));
      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException('Speed server answered ${response.statusCode}');
      }
      await for (final chunk in response) {
        if (meter.stopped) return;
        meter.add(chunk.length);
      }
    }
  }

  static final Uint8List _payload = () {
    final random = Random();
    final data = Uint8List(8 * 1024 * 1024);
    for (var i = 0; i < data.length; i++) {
      data[i] = random.nextInt(256);
    }
    return data;
  }();

  Future<void> _upload(HttpClient client, _Meter meter) async {
    var size = 128 * 1024;
    while (!meter.stopped) {
      final watch = Stopwatch()..start();
      final request = await _post(client, Uri.parse('$base/__up'));
      request.headers.contentType = ContentType.binary;
      request.contentLength = size;
      request.add(Uint8List.sublistView(_payload, 0, size));
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode != 200) {
        throw HttpException('Speed server answered ${response.statusCode}');
      }
      if (meter.stopped) return;
      // Only confirmed uploads count, since the socket buffers the rest.
      meter.add(size);
      if (watch.elapsedMilliseconds < 700 && size < _payload.length) {
        size *= 2;
      }
    }
  }
}

class _Meter {
  final watch = Stopwatch()..start();
  int bytes = 0;
  int _baseBytes = 0;
  Duration _baseTime = Duration.zero;
  Duration _lastTime = Duration.zero;
  bool stopped = false;

  void add(int count) {
    bytes += count;
    _lastTime = watch.elapsed;
  }

  void tick(Duration warmup) {
    if (warmup > Duration.zero &&
        _baseTime == Duration.zero &&
        watch.elapsed >= warmup) {
      _baseBytes = bytes;
      _baseTime = watch.elapsed;
    }
  }

  double get speed {
    if (_baseTime > Duration.zero &&
        _lastTime - _baseTime > const Duration(milliseconds: 500)) {
      return megabitsPerSecond(bytes - _baseBytes, _lastTime - _baseTime);
    }
    return megabitsPerSecond(bytes, _lastTime);
  }
}
