import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// The sound output, kept small so playback logic can be tested.
abstract class AudioEngine {
  Stream<Duration> get positions;
  Stream<void> get completions;

  /// Loads a file path or a web address and returns its length.
  Future<Duration?> load(String source, {required bool local, String? mime});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration to);
  Future<void> stop();
  Future<void> setVolume(double volume);
  Future<void> dispose();
}

class DeviceAudioEngine implements AudioEngine {
  DeviceAudioEngine() {
    // A timer keeps reporting while the window is hidden.
    _player.positionUpdater = TimerPositionUpdater(
      getPosition: _player.getCurrentPosition,
      interval: const Duration(milliseconds: 500),
    );
    _ready = _player.setReleaseMode(ReleaseMode.stop);
  }

  final _player = AudioPlayer();
  late final Future<void> _ready;

  @override
  Stream<Duration> get positions => _player.onPositionChanged;

  @override
  Stream<void> get completions => _player.onPlayerComplete;

  @override
  Future<Duration?> load(
    String source, {
    required bool local,
    String? mime,
  }) async {
    await _ready;
    await _player.stop();
    final next = local
        ? DeviceFileSource(source, mimeType: mime)
        : UrlSource(source, mimeType: mime);
    // Reloading the same source on macOS sends no new duration.
    if (source == _source && _length != null && _mac) {
      await _player.setSource(next);
      return _length;
    }
    _source = null;
    _length = await _loadWithLength(_player, next);
    _source = source;
    return _length;
  }

  String? _source;
  Duration? _length;

  @override
  Future<void> play() => _player.resume();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration to) => _player.seek(to);

  @override
  Future<void> stop() {
    _source = null;
    return _player.release();
  }

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> dispose() => _player.dispose();
}

/// Length of a local audio file, or null when it cannot be played.
Future<Duration?> probeAudio(String path, String? mime) async {
  final player = AudioPlayer();
  try {
    return await _loadWithLength(
      player,
      DeviceFileSource(path, mimeType: mime),
    ).timeout(const Duration(seconds: 10));
  } finally {
    await player.dispose();
  }
}

bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;

/// Loads [source] and returns its length. On macOS the plugin answers
/// `getDuration` twice, so the length is taken from the duration event.
Future<Duration?> _loadWithLength(AudioPlayer player, Source source) async {
  if (!_mac) {
    await player.setSource(source);
    return player.getDuration();
  }
  final length = Completer<Duration>();
  final watch = player.onDurationChanged.listen((value) {
    if (value > Duration.zero && !length.isCompleted) length.complete(value);
  }, onError: (Object _) {});
  try {
    await player.setSource(source);
    return await length.future
        .then<Duration?>((value) => value)
        .timeout(const Duration(milliseconds: 500), onTimeout: () => null);
  } finally {
    await watch.cancel();
  }
}
