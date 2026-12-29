import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/models/chat.dart' show chatKey;
import '../../domain/models/music.dart';
import '../../domain/models/youtube.dart';
import 'youtube_backend.dart';

/// Shared YouTube links for the signed-in person.
class YoutubeController extends ChangeNotifier {
  YoutubeController({
    required String meId,
    required this.myName,
    YoutubeBackend Function()? backend,
    this.handoverDelay = const Duration(seconds: 8),
  }) : me = chatKey(meId),
       _makeBackend = backend ?? FirebaseYoutubeBackend.new;

  final String me;
  final String myName;
  final YoutubeBackend Function() _makeBackend;
  final Duration handoverDelay;

  YoutubeBackend? _backend;
  final List<StreamSubscription<Object?>> _watches = [];
  Timer? _heartbeat;
  Timer? _handover;
  Timer? _sync;
  bool _disposed = false;
  bool _online = true;

  List<YoutubeVideo> videos = const [];
  Map<String, YoutubeVideo> _byId = const {};
  List<MusicRoom> _rooms = const [];
  bool loaded = false;
  String? error;

  YoutubeVideo? current;
  bool playing = false;
  Duration duration = Duration.zero;
  final position = ValueNotifier<Duration>(Duration.zero);

  int videoTab = 0;
  String? _roomId;
  int _joinedAt = 0;
  bool _entering = false;
  bool _leaving = false;
  RoomPlayback? _applied;
  int _playerEpoch = 0;
  int seekEpoch = 0;

  /// False while the player page is not on screen, so a close does not
  /// count as the person pausing.
  bool _playerOpen = false;

  int get now => _backend?.now() ?? DateTime.now().millisecondsSinceEpoch;
  int get playerEpoch => _playerEpoch;

  YoutubeVideo? video(String id) => _byId[id];

  List<MusicRoom> get rooms => [
    for (final room in _rooms)
      if (room.id == _roomId || room.active(now).isNotEmpty) room,
  ];

  MusicRoom? get room => _find(_roomId);
  bool get inRoom => _roomId != null;
  bool get isHost => room != null && room!.hostId == me;
  bool get canControl => !inRoom || isHost;
  bool get active => current != null || inRoom;

  MusicRoom? _find(String? id) {
    for (final room in _rooms) {
      if (room.id == id) return room;
    }
    return null;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void showTab(int tab) {
    videoTab = tab;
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

  void start() {
    if (_backend != null || _disposed) return;
    final backend = _backend = _makeBackend();
    void failed(Object cause) {
      loaded = true;
      _fail('Videos could not be loaded.', cause);
    }

    _watches.addAll([
      backend.watchVideos().listen((list) {
        videos = list;
        _byId = {for (final video in list) video.id: video};
        loaded = true;
        final playingNow = current;
        if (playingNow != null && !_byId.containsKey(playingNow.id)) {
          current = null;
          playing = false;
        }
        _syncRoom();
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

  bool canRemove(YoutubeVideo video, {required bool isAdmin}) =>
      isAdmin || (me.isNotEmpty && chatKey(video.adderId) == me);

  Future<YoutubeVideo?> addLink(String raw) async {
    final videoId = youtubeId(raw);
    if (videoId == null) {
      _fail('Paste a YouTube video link.');
      return null;
    }
    for (final video in videos) {
      if (video.videoId == videoId) return video;
    }
    final backend = _backend;
    if (backend == null) return null;
    var title = 'YouTube video';
    var channel = '';
    var thumb = youtubeThumbUrl(videoId);
    try {
      final meta = await backend.lookup(videoId);
      if (meta.title.trim().isNotEmpty) title = meta.title.trim();
      channel = meta.channel.trim();
      if (meta.thumb.trim().isNotEmpty) thumb = meta.thumb.trim();
    } on Object catch (cause) {
      debugPrint('YouTube details were not read: $cause');
    }
    final video = YoutubeVideo(
      id: videoId,
      videoId: videoId,
      title: title,
      channel: channel,
      url: youtubeWatchUrl(videoId),
      thumb: thumb,
      adderId: me,
      adderName: myName,
      addedAt: DateTime.now().millisecondsSinceEpoch,
    );
    try {
      await backend.saveVideo(video);
      videos = [video, ...videos.where((item) => item.id != video.id)];
      _byId = {..._byId, video.id: video};
      _changed();
      return video;
    } on Object catch (cause) {
      _fail('The video link was not saved.', cause);
      return null;
    }
  }

  Future<void> deleteVideo(YoutubeVideo video, {bool isAdmin = false}) async {
    if (!canRemove(video, isAdmin: isAdmin)) {
      _fail('Only an admin or the person who added this video can remove it.');
      return;
    }
    try {
      await _backend!.deleteVideo(video.id);
    } on Object catch (cause) {
      _fail('The video was not removed.', cause);
    }
  }

  Future<void> play(String id) async {
    final video = _byId[id];
    if (video == null || !canControl) return;
    if (inRoom) return _setRoom(id);
    current = video;
    playing = true;
    position.value = Duration.zero;
    duration = Duration.zero;
    _playerEpoch++;
    _changed();
  }

  String? _neighbor(int by) {
    final id = current?.id;
    final i = videos.indexWhere((video) => video.id == id);
    final j = i + by;
    if (i < 0 || j < 0 || j >= videos.length) return null;
    return videos[j].id;
  }

  Future<void> next() async {
    if (!canControl) return;
    final id = _neighbor(1);
    if (id != null) await play(id);
  }

  Future<void> previous() async {
    if (current == null || !canControl) return;
    if (position.value > const Duration(seconds: 3)) {
      return seek(Duration.zero);
    }
    final id = _neighbor(-1);
    if (id != null) await play(id);
  }

  Future<void> toggle() async {
    if (current == null || !canControl) return;
    if (inRoom) {
      final state = room!.playback;
      return _setRoom(
        state.songId,
        playing: !state.playing,
        at: state.positionAt(now),
      );
    }
    playing = !playing;
    _changed();
  }

  Future<void> seek(Duration to) async {
    if (current == null || !canControl) return;
    final capped = duration > Duration.zero && to > duration ? duration : to;
    final at = capped < Duration.zero ? Duration.zero : capped;
    seekEpoch++;
    position.value = at;
    _changed();
    if (inRoom) {
      final state = room!.playback;
      return _setRoom(
        state.songId,
        playing: state.playing,
        at: at.inMilliseconds,
      );
    }
  }

  Future<void> stop() async {
    if (inRoom) return leaveRoom();
    current = null;
    playing = false;
    position.value = Duration.zero;
    _changed();
  }

  void playerOpened() => _playerOpen = true;

  void playerClosed() => _playerOpen = false;

  void onPlayer(YoutubeEvent event) {
    if (!_playerOpen) return;
    if (event.duration > 0) {
      duration = Duration(milliseconds: (event.duration * 1000).round());
    }
    if (event.type == 'tick' || event.ready || event.type == 'state') {
      position.value = Duration(milliseconds: (event.time * 1000).round());
    }
    if (!inRoom) {
      if (event.playing) playing = true;
      if (event.paused || event.ended) playing = false;
      if (event.ended) {
        position.value = duration;
        unawaited(next());
      }
    } else if (isHost && (event.paused || event.playing || event.ended)) {
      final state = room?.playback;
      if (state != null && state.songId.isNotEmpty) {
        final at = (event.time * 1000).round();
        if (event.ended) {
          final upcoming = _neighbor(1);
          if (upcoming != null) {
            unawaited(play(upcoming));
          } else {
            unawaited(_setRoom(state.songId, playing: false, at: at));
          }
        } else if (event.playing != state.playing) {
          unawaited(_setRoom(state.songId, playing: event.playing, at: at));
        }
      }
    }
    if (event.type == 'error') {
      _fail('This video cannot be played here. It may block embedding.');
    }
    _changed();
  }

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

  Future<bool> _enter(Future<String> Function(YoutubeBackend) action) async {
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
      _sync?.cancel();
      _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) => _beat());
      _sync = Timer.periodic(const Duration(seconds: 2), (_) => _syncRoom());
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
      debugPrint('Could not rejoin the video room: $cause');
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
    _applied = state;
    if (state.songId.isEmpty) {
      if (current != null) {
        current = null;
        playing = false;
        _changed();
      }
      return;
    }
    final video = _byId[state.songId];
    if (video == null) {
      if (loaded && isHost) unawaited(_setRoom('', playing: false));
      return;
    }
    final changed = current?.id != video.id;
    current = video;
    playing = state.playing;
    position.value = Duration(milliseconds: state.positionAt(now));
    if (changed) _playerEpoch++;
    _changed();
  }

  Future<void> _setRoom(
    String videoId, {
    bool playing = true,
    int at = 0,
  }) async {
    final here = room;
    if (here == null || here.hostId != me) return;
    try {
      await _backend!.setPlayback(
        here.id,
        RoomPlayback(
          songId: videoId,
          title: _byId[videoId]?.title ?? '',
          playing: playing,
          positionMs: at,
          at: now,
        ),
      );
    } on Object catch (cause) {
      _fail('The room was not updated.', cause);
    }
  }

  Future<void> leaveRoom() async {
    final id = _roomId;
    final here = room;
    if (id == null || _leaving) return;
    final backend = _backend!;
    _leaving = true;
    _exitRoom();
    try {
      final others = [
        for (final member in here?.active(now) ?? const <RoomMember>[])
          if (member.id != me) member,
      ];
      if (here == null || others.isEmpty) {
        await backend.closeRoom(id, me);
        return;
      }
      if (here.hostId == me) await backend.setHost(id, others.first.id);
      await backend.leaveRoom(id, me);
    } on Object catch (cause) {
      debugPrint('Leaving the video room was not confirmed: $cause');
      try {
        await backend.leaveRoom(id, me);
      } on Object catch (again) {
        debugPrint('Leaving the video room was not confirmed: $again');
      }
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
      await _backend!.closeRoom(id, me);
    } on Object catch (cause) {
      debugPrint('Closing the video room was not confirmed: $cause');
    } finally {
      _leaving = false;
    }
  }

  void _exitRoom() {
    _roomId = null;
    _applied = null;
    _heartbeat?.cancel();
    _sync?.cancel();
    _handover?.cancel();
    _handover = null;
    current = null;
    playing = false;
    _changed();
  }

  RoomPlayback? get applied => _applied;

  @override
  void dispose() {
    if (_disposed) return;
    final backend = _backend;
    final leaving = leaveRoom();
    _disposed = true;
    for (final watch in _watches) {
      watch.cancel();
    }
    unawaited(leaving.whenComplete(() => backend?.dispose()));
    position.dispose();
    super.dispose();
  }
}
