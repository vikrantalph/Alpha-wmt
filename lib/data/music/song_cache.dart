import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../domain/models/music.dart';

/// Keeps played songs on disk, dropping the least recently played first.
class SongCache extends ChangeNotifier {
  SongCache({
    Future<Directory> Function()? folder,
    http.Client? client,
    this.limitBytes = 500 * 1024 * 1024,
  }) : _folder = folder ?? _defaultFolder,
       _client = client ?? http.Client();

  final Future<Directory> Function() _folder;
  final http.Client _client;
  final int limitBytes;

  Future<Directory>? _ready;
  final Map<String, Future<String?>> _saving = {};
  final Set<String> _names = {};
  int _bytes = 0;
  int _generation = 0;

  /// The file in use, which eviction leaves alone.
  String? pinned;

  int get bytes => _bytes;

  static Future<Directory> _defaultFolder() async {
    final base = await getApplicationCacheDirectory();
    return Directory('${base.path}${Platform.pathSeparator}music');
  }

  String _name(Song song) =>
      '${song.id.replaceAll(RegExp(r'[^\w-]'), '_')}.${song.extension}';

  String _base(File file) => file.uri.pathSegments.last;

  bool has(Song song) => _names.contains(_name(song));

  Future<Directory> open() => _ready ??= () async {
    final dir = await _folder();
    await dir.create(recursive: true);
    await for (final entry in dir.list()) {
      if (entry is! File) continue;
      if (entry.path.endsWith('.part')) {
        await _delete(entry);
      } else {
        _names.add(_base(entry));
        _bytes += await entry.length();
      }
    }
    notifyListeners();
    return dir;
  }();

  Future<File> _file(Song song) async {
    final dir = await open();
    return File('${dir.path}${Platform.pathSeparator}${_name(song)}');
  }

  /// Path of the saved copy, or null when there is none.
  Future<String?> find(Song song) async {
    try {
      final file = await _file(song);
      if (!await file.exists()) return null;
      final length = await file.length();
      if (length == 0 || (song.size > 0 && length != song.size)) {
        await remove(song);
        return null;
      }
      try {
        await file.setLastModified(DateTime.now());
      } on FileSystemException {
        // The copy is still usable.
      }
      return file.path;
    } on Object catch (error) {
      debugPrint('Song cache was not read: $error');
      return null;
    }
  }

  /// Saves [song] for next time and returns its path.
  Future<String?> save(Song song) {
    final name = _name(song);
    return _saving[name] ??= _save(song).whenComplete(() {
      _saving.remove(name);
    });
  }

  Future<String?> _save(Song song) async {
    final generation = _generation;
    File? part;
    try {
      final cached = await find(song);
      if (cached != null) return cached;
      if (song.size > limitBytes) return null;
      final file = await _file(song);
      part = File('${file.path}.part');
      final response = await _client
          .send(http.Request('GET', Uri.parse(song.url)))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        await response.stream.drain<void>();
        return null;
      }
      final sink = part.openWrite();
      var length = 0;
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 30),
        )) {
          length += chunk.length;
          sink.add(chunk);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      final expected = song.size > 0 ? song.size : response.contentLength;
      if (length == 0 ||
          (expected != null && length != expected) ||
          generation != _generation) {
        await _delete(part);
        return null;
      }
      await part.rename(file.path);
      _names.add(_name(song));
      _bytes += length;
      await _evict(keep: _name(song));
      notifyListeners();
      return file.path;
    } on Object catch (error) {
      debugPrint('Song was not cached: $error');
      if (part != null) await _delete(part);
      return null;
    }
  }

  Future<void> _evict({required String keep}) async {
    if (_bytes <= limitBytes) return;
    final dir = await open();
    final files = <(File, FileStat)>[];
    await for (final entry in dir.list()) {
      if (entry is File && !entry.path.endsWith('.part')) {
        files.add((entry, await entry.stat()));
      }
    }
    files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    for (final (file, stat) in files) {
      if (_bytes <= limitBytes) break;
      final name = _base(file);
      if (name == keep || file.path == pinned) continue;
      if (await _delete(file)) {
        _names.remove(name);
        _bytes -= stat.size;
      }
    }
  }

  Future<void> remove(Song song) async {
    try {
      final file = await _file(song);
      if (!await file.exists()) return;
      final length = await file.length();
      if (await _delete(file)) {
        _names.remove(_name(song));
        _bytes -= length;
        notifyListeners();
      }
    } on Object catch (error) {
      debugPrint('Cached song was not removed: $error');
    }
  }

  Future<void> clear() async {
    _generation++;
    final dir = await open();
    await for (final entry in dir.list()) {
      if (entry is! File || entry.path.endsWith('.part')) continue;
      final length = await entry.length();
      if (await _delete(entry)) {
        _names.remove(_base(entry));
        _bytes -= length;
      }
    }
    notifyListeners();
  }

  Future<bool> _delete(File file) async {
    try {
      await file.delete();
      return true;
    } on FileSystemException {
      return false;
    }
  }
}
