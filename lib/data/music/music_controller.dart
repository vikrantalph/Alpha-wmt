import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/chat.dart' show chatKey;
import '../../domain/models/music.dart';
import 'audio_engine.dart';
import 'music_backend.dart';
import 'song_cache.dart';

enum MusicRepeat { off, all, one }

enum ToolsPage { home, speed, music, video }

const maxSongBytes = 30 * 1024 * 1024;

/// Music for the signed-in person. It lives with the session, so songs keep
/// playing on every tab.
class MusicController extends ChangeNotifier {
  MusicController({
    required String meId,
    required this.myName,
    MusicBackend Function()? backend,
    AudioEngine Function()? engine,
    SongCache? cache,
    this.handoverDelay = const Duration(seconds: 8),
  }) : me = chatKey(meId),
       _makeBackend = backend ?? FirebaseMusicBackend.new,
       _makeEngine = engine ?? DeviceAudioEngine.new,
       cache = cache ?? SongCache();

  final String me;
  final String myName;
  final MusicBackend Function() _makeBackend;
  final AudioEngine Function() _makeEngine;
  final SongCache cache;

  /// Wait before taking over from a host who dropped off.
  final Duration handoverDelay;

  /// Where the Tools tab is, kept while the person visits other tabs.
  ToolsPage page = ToolsPage.home;
  int musicTab = 0;

  MusicBackend? _backend;
  AudioEngine? _engine;
  final List<StreamSubscription<Object?>> _watches = [];
  Timer? _heartbeat;
  Timer? _watchdog;
  Timer? _handover;
  bool _disposed = false;
  bool _online = true;

  List<Song> songs = const [];
  Map<String, Song> _byId = const {};
  List<Playlist> playlists = const [];
  List<MusicRoom> _rooms = const [];
  bool loaded = false;
  String? error;

  Song? current;
  bool playing = false;
  bool loading = false;
  bool fromCache = false;
  Duration duration = Duration.zero;
  final position = ValueNotifier<Duration>(Duration.zero);
  double volume = 0.8;

  List<String> _queue = const [];
  List<String> _original = const [];
  bool shuffle = false;
  MusicRepeat repeat = MusicRepeat.off;

  String? _roomId;
  bool _leaving = false;
  int _joinedAt = 0;
  bool _entering = false;
  RoomPlayback? _applied;

  Future<void> _chain = Future.value();
  int _loadId = 0;
  int _lastSeek = 0;

  int get now => _backend?.now() ?? DateTime.now().millisecondsSinceEpoch;

  Song? song(String id) => _byId[id];

  List<Song> songsOf(Iterable<String> ids) => [
    for (final id in ids) ?_byId[id],
  ];

  /// Rooms with someone in them.
  List<MusicRoom> get rooms => [
    for (final room in _rooms)
      if (room.id == _roomId || room.active(now).isNotEmpty) room,
  ];

  MusicRoom? get room => _find(_roomId);
  bool get inRoom => _roomId != null;
  bool get isHost => room != null && room!.hostId == me;
  bool get canControl => !inRoom || isHost;
  bool get active => current != null || inRoom || _entering;
  List<String> get queue => inRoom ? room?.playback.queue ?? const [] : _queue;

  MusicRoom? _find(String? id) {
    for (final room in _rooms) {
      if (room.id == id) return room;
    }
    return null;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void show(ToolsPage next) {
    page = next;
    _changed();
  }

  void showTab(int tab) {
    musicTab = tab;
    _changed();
  }

  void clearError() {
    error = null;
    _changed();
  }

  void _fail(String message, [Object? cause]) {
    if (cause != null) debugPrint('$message $cause');
    error = message;
    _changed();
  }

  /// Connects the first time music is opened.
  void start() {
    if (_backend != null || _disposed) return;
    final backend = _backend = _makeBackend();
    unawaited(cache.open().then((_) {}, onError: (Object _) {}));
    unawaited(_loadVolume());
    void failed(Object cause) {
      loaded = true;
      _fail('Music could not be loaded.', cause);
    }

    _watches.addAll([
      backend.watchSongs().listen((list) {
        songs = list;
        _byId = {for (final song in list) song.id: song};
        loaded = true;
        final playingNow = current;
        if (!inRoom &&
            playingNow != null &&
            !_byId.containsKey(playingNow.id)) {
          unawaited(next());
        }
        _syncRoom();
        _changed();
      }, onError: failed),
      backend.watchPlaylists().listen((list) {
        playlists = list;
        _changed();
      }, onError: failed),
      backend.watchRooms().listen((list) {
        _rooms = list;
        _onRooms();
        _changed();
      }, onError: failed),
      backend.watchConnection().listen((online) {
        _online = online;
        if (online) _rejoin();
      }, onError: (Object _) {}),
    ]);
  }

  // Library and playlists.

  Future<void> upload({
    required String path,
    required String fileName,
    required int size,
    required String title,
    required String artist,
    required void Function(double) onProgress,
  }) async {
    final ext = musicExtension(fileName);
    final length = await probeAudio(path, musicTypes[ext]);
    await _backend!.uploadSong(
      Song(
        id: '',
        title: title,
        artist: artist,
        url: '',
        extension: ext,
        durationMs: length?.inMilliseconds ?? 0,
        size: size,
        uploaderId: me,
        uploaderName: myName,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      ),
      path,
      onProgress,
    );
  }

  /// Only an admin or the person who added [song] can remove it.
  bool canRemove(Song song, {required bool isAdmin}) =>
      isAdmin || (me.isNotEmpty && chatKey(song.uploaderId) == me);

  Future<void> deleteSong(Song song, {bool isAdmin = false}) async {
    if (!canRemove(song, isAdmin: isAdmin)) {
      _fail('Only an admin or the person who added this song can remove it.');
      return;
    }
    await _guard('The song was not removed.', () async {
      await _backend!.deleteSong(song);
      await cache.remove(song);
    });
  }

  Playlist createPlaylist(String name, {List<String> songs = const []}) {
    final playlist = Playlist(
      id: _backend!.newPlaylistId(),
      name: name,
      songIds: songs,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      ownerId: me,
      ownerName: myName,
    );
    playlists = [playlist, ...playlists];
    savePlaylist(playlist);
    return playlist;
  }

  /// Only an admin or the person who created [playlist] can change it.
  bool canManage(Playlist playlist, {required bool isAdmin}) =>
      isAdmin || (me.isNotEmpty && chatKey(playlist.ownerId) == me);

  void savePlaylist(Playlist playlist, {bool isAdmin = false}) {
    if (!canManage(playlist, isAdmin: isAdmin)) {
      _fail(
        'Only an admin or the person who created this playlist can change it.',
      );
      return;
    }
    playlists = [
      for (final item in playlists) item.id == playlist.id ? playlist : item,
    ];
    _changed();
    unawaited(
      _guard(
        'The playlist was not saved.',
        () => _backend!.savePlaylist(playlist),
      ),
    );
  }

  void addToPlaylist(Playlist playlist, Song song, {bool isAdmin = false}) {
    if (playlist.songIds.contains(song.id)) return;
    savePlaylist(
      playlist.copyWith(songIds: [...playlist.songIds, song.id]),
      isAdmin: isAdmin,
    );
  }

  /// Deletes the playlist only. Its songs stay in the library.
  Future<void> deletePlaylist(Playlist playlist, {bool isAdmin = false}) async {
    if (!canManage(playlist, isAdmin: isAdmin)) {
      _fail(
        'Only an admin or the person who created this playlist can delete it.',
      );
      return;
    }
    await _guard(
      'The playlist was not deleted.',
      () => _backend!.deletePlaylist(playlist.id),
    );
  }

  Future<void> _guard(String message, Future<void> Function() action) async {
    try {
      await action();
    } on Object catch (cause) {
      _fail(message, cause);
    }
  }

  // Sound output.

  AudioEngine get _audio {
    final existing = _engine;
    if (existing != null) return existing;
    final engine = _engine = _makeEngine();
    _watches.addAll([
      engine.positions.listen(_onPosition, onError: (Object _) {}),
      engine.completions.listen(
        (_) => _onCompleted(),
        onError: (Object cause) =>
            _fail('This song could not be played.', cause),
      ),
    ]);
    return engine;
  }

  /// Runs sound commands one at a time.
  Future<void> _run(Future<void> Function(AudioEngine audio) action) {
    return _chain = _chain.then((_) async {
      if (_disposed) return;
      try {
        await action(_audio);
      } on Object catch (cause) {
        debugPrint('Audio command failed: $cause');
      }
    });
  }

  Future<void> _load(Song song, {required int Function() startAt}) {
    final id = ++_loadId;
    current = song;
    loading = true;
    fromCache = false;
    duration = song.duration;
    position.value = Duration(milliseconds: startAt());
    error = null;
    _changed();
    _hush();
    return _run((audio) async {
      if (id != _loadId) return;
      try {
        await audio.pause();
        Duration? length;
        final cached = await cache.find(song);
        var local = false;
        if (cached != null) {
          try {
            cache.pinned = cached;
            length = await audio.load(cached, local: true, mime: song.mimeType);
            local = true;
          } on Object {
            await cache.remove(song);
          }
        }
        if (!local) {
          cache.pinned = null;
          try {
            length = await audio.load(
              song.url,
              local: false,
              mime: song.mimeType,
            );
            unawaited(cache.save(song));
          } on Object {
            // Some systems cannot stream the file but can play a saved copy.
            final saved = await cache.save(song);
            if (saved == null) rethrow;
            cache.pinned = saved;
            length = await audio.load(saved, local: true, mime: song.mimeType);
            local = true;
          }
        }
        if (id != _loadId || _disposed) return;
        fromCache = local;
        if (length != null && length > Duration.zero) duration = length;
        await audio.setVolume(volume);
        final at = startAt();
        if (inRoom &&
            playing &&
            duration > Duration.zero &&
            at >= duration.inMilliseconds) {
          loading = false;
          _changed();
          _onCompleted();
          return;
        }
        if (at > 300) await _seekAudio(audio, at);
        if (id != _loadId || _disposed) return;
        if (playing) await audio.play();
        loading = false;
        _changed();
        _prefetch();
      } on Object catch (cause) {
        if (id != _loadId) return;
        loading = false;
        playing = false;
        _fail('“${song.title}” could not be played.', cause);
      }
    });
  }

  Future<void> _seekAudio(AudioEngine audio, int ms) async {
    if (_disposed) return;
    _lastSeek = now;
    position.value = Duration(milliseconds: ms);
    try {
      // A slow seek must not hold up the next play, pause, or song change.
      await audio
          .seek(Duration(milliseconds: ms))
          .timeout(const Duration(seconds: 3));
    } on Object catch (cause) {
      debugPrint('Seek did not finish: $cause');
    }
  }

  /// Silences the output at once, ahead of any queued command.
  void _hush() {
    final engine = _engine;
    if (engine == null || _disposed) return;
    unawaited(engine.pause().catchError((Object _) {}));
  }

  void _prefetch() {
    final id = current?.id;
    if (id == null) return;
    final list = queue;
    final i = list.indexOf(id);
    if (i < 0 || i + 1 >= list.length) return;
    final upcoming = _byId[list[i + 1]];
    if (upcoming != null) unawaited(cache.save(upcoming));
  }

  Future<void> _silence() {
    _loadId++;
    current = null;
    playing = false;
    loading = false;
    duration = Duration.zero;
    position.value = Duration.zero;
    cache.pinned = null;
    _changed();
    _hush();
    return _engine == null ? Future.value() : _run((audio) => audio.stop());
  }

  void _onPosition(Duration value) {
    if (_disposed || loading || current == null) return;
    final applied = _applied;
    if (inRoom && applied != null && !applied.playing) return;
    position.value = value;
    if (!inRoom || applied == null || !applied.playing || !playing) return;
    final expected = applied.positionAt(now);
    if (duration > Duration.zero && expected >= duration.inMilliseconds) {
      return;
    }
    if ((value.inMilliseconds - expected).abs() > roomDriftMs &&
        now - _lastSeek > 4000) {
      _lastSeek = now;
      unawaited(
        _run((audio) async {
          if (identical(_applied, applied)) {
            await _seekAudio(audio, applied.positionAt(now));
          }
        }),
      );
    }
  }

  void _onCompleted() {
    if (_disposed || current == null || loading) return;
    if (inRoom) {
      final state = _applied;
      if (state == null || !state.playing) return;
      final left = duration.inMilliseconds - state.positionAt(now);
      if (duration > Duration.zero && left > 5000) {
        // A late event from the previous song.
        unawaited(_applyState());
        return;
      }
      playing = false;
      _changed();
      if (isHost) unawaited(_advanceRoom(auto: true));
      return;
    }
    if (repeat == MusicRepeat.one) {
      unawaited(_playSolo(current!.id));
      return;
    }
    final upcoming = _soloNext();
    if (upcoming != null) {
      unawaited(_playSolo(upcoming));
    } else {
      playing = false;
      position.value = Duration.zero;
      _changed();
      unawaited(_run((audio) => audio.seek(Duration.zero)));
    }
  }

  // Controls shared by solo and room listening.

  /// Plays [songId] and continues through [list].
  Future<void> play(String songId, List<String> list) async {
    if (!canControl) {
      _fail('Only the host can change the song in this room.');
      return;
    }
    final ids = list.contains(songId) ? [...list] : [songId, ...list];
    if (inRoom) return _setRoom(songId, queue: ids);
    _original = ids;
    _queue = shuffle ? _shuffled(ids, songId) : ids;
    await _playSolo(songId);
  }

  List<String> _shuffled(List<String> ids, String first) => [
    first,
    ...([
      for (final id in ids)
        if (id != first) id,
    ]..shuffle(Random())),
  ];

  Future<void> _playSolo(String id) async {
    final song = _byId[id];
    if (song == null) return;
    playing = true;
    await _load(song, startAt: () => 0);
  }

  String? _step(List<String> list, int by, {bool wrap = false}) {
    final id = inRoom ? room?.playback.songId : current?.id;
    final i = list.indexOf(id ?? '');
    for (var n = 1; n <= list.length; n++) {
      var j = i + by * n;
      if (j < 0 || j >= list.length) {
        if (!wrap) return null;
        j %= list.length;
      }
      if (_byId.containsKey(list[j])) return list[j];
    }
    return null;
  }

  String? _soloNext() => _step(_queue, 1, wrap: repeat == MusicRepeat.all);

  Future<void> toggle() async {
    final song = current;
    if (song == null || !canControl) return;
    if (inRoom) {
      final state = room!.playback;
      var at = state.positionAt(now);
      if (!state.playing &&
          duration > Duration.zero &&
          at >= duration.inMilliseconds - 500) {
        at = 0;
      }
      return _setRoom(state.songId, playing: !state.playing, at: at);
    }
    if (error != null && !playing) return _playSolo(song.id);
    playing = !playing;
    _changed();
    if (loading) return;
    final resume = playing;
    await _run((audio) => resume ? audio.play() : audio.pause());
  }

  Future<void> seek(Duration to) async {
    if (current == null || !canControl || loading) return;
    if (inRoom) {
      final state = room!.playback;
      return _setRoom(
        state.songId,
        playing: state.playing,
        at: to.inMilliseconds,
      );
    }
    position.value = to;
    await _run((audio) => _seekAudio(audio, to.inMilliseconds));
  }

  Future<void> next() async {
    if (inRoom) return isHost ? _advanceRoom(auto: false) : null;
    final upcoming = _soloNext();
    if (upcoming != null) return _playSolo(upcoming);
    if (current != null && !_byId.containsKey(current!.id)) await stop();
  }

  Future<void> previous() async {
    if (current == null || !canControl) return;
    final before = inRoom
        ? _step(queue, -1)
        : _step(_queue, -1, wrap: repeat == MusicRepeat.all);
    if (position.value > const Duration(seconds: 3) || before == null) {
      return seek(Duration.zero);
    }
    return inRoom ? _setRoom(before) : _playSolo(before);
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    final id = current?.id;
    if (id != null) _queue = shuffle ? _shuffled(_original, id) : _original;
    _changed();
  }

  void cycleRepeat() {
    repeat = MusicRepeat.values[(repeat.index + 1) % MusicRepeat.values.length];
    _changed();
  }

  /// Stops solo playback, or leaves the room.
  Future<void> stop() async {
    if (inRoom) return leaveRoom();
    _queue = _original = const [];
    await _silence();
  }

  Future<void> _loadVolume() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getDouble(
        'music_volume',
      );
      if (saved != null) {
        volume = saved.clamp(0, 1);
        _changed();
      }
    } on Object {
      // Keep the default.
    }
  }

  void setVolume(double value) {
    volume = value.clamp(0, 1);
    _changed();
    final engine = _engine;
    if (engine != null) unawaited(engine.setVolume(volume));
    unawaited(
      SharedPreferences.getInstance().then(
        (prefs) => prefs.setDouble('music_volume', volume),
      ),
    );
  }

  // Rooms.

  RoomMember get _presence =>
      RoomMember(id: me, name: myName, joinedAt: _joinedAt, seenAt: now);

  Future<bool> createRoom(String name) =>
      _enter((backend) => backend.createRoom(name, _presence));

  Future<bool> joinRoom(String id) async {
    if (_roomId == id) return true;
    if (_find(id) == null) {
      _fail('This room has closed.');
      return false;
    }
    return _enter((backend) async {
      await backend.enterRoom(id, _presence);
      return id;
    });
  }

  Future<bool> _enter(Future<String> Function(MusicBackend) action) async {
    final backend = _backend;
    if (backend == null || _entering) return false;
    _entering = true;
    await stop();
    _joinedAt = now;
    error = null;
    try {
      final id = await action(backend).timeout(const Duration(seconds: 15));
      if (_disposed) {
        unawaited(backend.leaveRoom(id, me));
        return false;
      }
      _roomId = id;
      _applied = null;
      _heartbeat?.cancel();
      _watchdog?.cancel();
      _watchdog = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _watchRoom(),
      );
      _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) => _beat());
      _onRooms(justEntered: true);
      _changed();
      return true;
    } on Object catch (cause) {
      _fail('Could not enter the room. Check your connection.', cause);
      return false;
    } finally {
      _entering = false;
      _changed();
    }
  }

  void _beat() {
    final id = _roomId;
    final here = room;
    if (id == null || here == null || !_online) return;
    if (here.member(me) == null) {
      _rejoin();
    } else {
      unawaited(_backend!.heartbeat(id, me).catchError((Object _) {}));
    }
    _checkHost();
    _changed();
  }

  bool _rejoining = false;

  Future<void> _rejoin() async {
    final id = _roomId;
    if (id == null || room == null || !_online || _rejoining || _leaving) {
      return;
    }
    _rejoining = true;
    try {
      await _backend!.enterRoom(id, _presence);
      if (_leaving || _roomId != id) await _backend!.leaveRoom(id, me);
    } on Object catch (cause) {
      debugPrint('Could not rejoin the room: $cause');
    } finally {
      _rejoining = false;
    }
  }

  void _onRooms({bool justEntered = false}) {
    if (!inRoom) return;
    final here = room;
    if (here == null) {
      if (justEntered) return;
      _exitRoom();
      _fail('The room was closed.');
      return;
    }
    if (here.member(me) == null && !justEntered) _rejoin();
    _checkHost();
    _syncRoom();
  }

  void _checkHost() {
    final here = room;
    final claim =
        here != null && _online && here.hostId != me && here.hostAt(now) == me;
    if (!claim) {
      _handover?.cancel();
      _handover = null;
      return;
    }
    _handover ??= Timer(handoverDelay, () {
      _handover = null;
      final latest = room;
      if (latest == null || !_online) return;
      if (latest.hostId != me && latest.hostAt(now) == me) {
        unawaited(_backend!.setHost(latest.id, me).catchError((Object _) {}));
      }
    });
  }

  void _syncRoom() {
    final here = room;
    if (here == null) return;
    final state = here.playback;
    final before = _applied;
    if (before != null && before.sameAs(state)) {
      _applied = state;
      if (isHost &&
          loaded &&
          state.songId.isNotEmpty &&
          !_byId.containsKey(state.songId)) {
        unawaited(_advanceRoom(auto: true));
        return;
      }
      // A new host picks up a song that ended while nobody was hosting.
      if (isHost &&
          state.playing &&
          !playing &&
          !loading &&
          error == null &&
          current?.id == state.songId) {
        unawaited(_advanceRoom(auto: true));
      }
      return;
    }
    if (state.songId.isEmpty) {
      _applied = state;
      if (current != null) unawaited(_silence());
      return;
    }
    final song = _byId[state.songId];
    if (song == null) {
      if (loaded && !isHost && current != null) {
        _applied = null;
        unawaited(_silence());
      }
      if (loaded && isHost) {
        _applied = state;
        unawaited(_advanceRoom(auto: true));
      }
      return;
    }
    _applied = state;
    final sameSong = current?.id == song.id && error == null;
    playing = state.playing;
    int expected() => (_applied ?? state).positionAt(now);
    if (!sameSong) {
      unawaited(_load(song, startAt: expected));
      return;
    }
    position.value = Duration(milliseconds: expected());
    _changed();
    if (!playing) _hush();
    unawaited(_applyState());
  }

  /// Brings the loaded song in line with the room.
  Future<void> _applyState() {
    final id = _loadId;
    return _run((audio) async {
      final state = _applied;
      if (id != _loadId || state == null) return;
      if (!state.playing) await audio.pause();
      await _seekAudio(audio, state.positionAt(now));
      if (id != _loadId) return;
      await (playing ? audio.play() : audio.pause());
    });
  }

  /// Catches anything missed, such as an end-of-song event.
  void _watchRoom() {
    final state = _applied;
    if (state == null || loading || _disposed) return;
    if (!state.playing || !playing || duration <= Duration.zero) return;
    if (state.positionAt(now) > duration.inMilliseconds + 3000) {
      _hush();
      _onCompleted();
    }
  }

  Future<void> _setRoom(
    String songId, {
    bool playing = true,
    int at = 0,
    List<String>? queue,
  }) async {
    final here = room;
    if (here == null || here.hostId != me) return;
    final list = queue ?? here.playback.queue;
    // Keep the shared queue to a window around the current song.
    final i = max(0, list.indexOf(songId));
    final window = list.length <= 200
        ? list
        : list.sublist(max(0, i - 20), min(list.length, max(0, i - 20) + 200));
    await _guard(
      'The room was not updated.',
      () => _backend!.setPlayback(
        here.id,
        RoomPlayback(
          songId: songId,
          title: _byId[songId]?.title ?? '',
          playing: playing,
          positionMs: at,
          at: now,
          queue: window,
        ),
      ),
    );
  }

  Future<void> _advanceRoom({required bool auto}) async {
    final state = room?.playback;
    if (state == null) return;
    final upcoming = _step(state.queue, 1);
    if (upcoming != null) return _setRoom(upcoming);
    if (!_byId.containsKey(state.songId)) return _setRoom('', playing: false);
    if (auto) return _setRoom(state.songId, playing: false);
  }

  /// Adds songs after what the room is playing.
  Future<void> addToRoomQueue(List<String> ids) async {
    final state = room?.playback;
    if (state == null || !isHost || ids.isEmpty) return;
    if (state.songId.isEmpty) return play(ids.first, ids);
    final list = [
      ...state.queue,
      for (final id in ids)
        if (!state.queue.contains(id)) id,
    ];
    await _guard(
      'The room was not updated.',
      () => _backend!.setQueue(_roomId!, list),
    );
  }

  /// Saves a new order for the room queue. The host uses this after a drag.
  Future<void> saveRoomQueue(List<String> queue) async {
    if (!isHost || _roomId == null) return;
    await _guard(
      'The room was not updated.',
      () => _backend!.setQueue(_roomId!, queue),
    );
  }

  Future<void> leaveRoom() async {
    final id = _roomId;
    final here = room;
    if (id == null || _leaving) return;
    final backend = _backend!;
    _leaving = true;
    _exitRoom();
    try {
      await _quietly(() async {
        try {
          final others = [
            for (final member in here?.active(now) ?? const <RoomMember>[])
              if (member.id != me) member,
          ];
          if (here == null || others.isEmpty) {
            // The last person out deletes the room.
            await backend.closeRoom(id, me);
            return;
          }
          if (here.hostId == me) await backend.setHost(id, others.first.id);
          await backend.leaveRoom(id, me);
        } on Object {
          await backend.leaveRoom(id, me);
        }
      });
    } finally {
      _leaving = false;
    }
  }

  Future<void> closeRoom() async {
    final id = _roomId;
    if (id == null || !isHost || _leaving) return;
    _leaving = true;
    _exitRoom();
    try {
      await _quietly(() => _backend!.closeRoom(id, me));
    } finally {
      _leaving = false;
    }
  }

  Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action().timeout(const Duration(seconds: 3));
    } on Object catch (cause) {
      debugPrint('Leaving the room was not confirmed: $cause');
    }
  }

  void _exitRoom() {
    _roomId = null;
    _applied = null;
    _heartbeat?.cancel();
    _watchdog?.cancel();
    _handover?.cancel();
    _handover = null;
    unawaited(_silence());
    _changed();
  }

  @override
  void dispose() {
    if (_disposed) return;
    final backend = _backend;
    final leaving = leaveRoom();
    _disposed = true;
    _loadId++;
    for (final watch in _watches) {
      watch.cancel();
    }
    unawaited(leaving.whenComplete(() => backend?.dispose()));
    final engine = _engine;
    if (engine != null) {
      unawaited(engine.dispose().catchError((Object _) {}));
    }
    position.dispose();
    super.dispose();
  }
}
