import 'dart:async';

import 'package:alpha_wmt/data/youtube/youtube_backend.dart';
import 'package:alpha_wmt/domain/models/music.dart';
import 'package:alpha_wmt/domain/models/youtube.dart';

class FakeYoutubeBackend implements YoutubeBackend {
  int clock = 1000000;
  final videos = <String, YoutubeVideo>{};
  final rooms = <String, Map<String, Object?>>{};
  final _changes = StreamController<void>.broadcast();

  Stream<T> _watch<T>(T Function() read) async* {
    yield read();
    yield* _changes.stream.map((_) => read());
  }

  void _emit() => _changes.add(null);

  @override
  int now() => clock;
  @override
  Stream<bool> watchConnection() => Stream.value(true);
  @override
  Stream<List<YoutubeVideo>> watchVideos() => _watch(
    () =>
        videos.values.toList()..sort((a, b) => b.addedAt.compareTo(a.addedAt)),
  );
  @override
  Future<YoutubeMeta> lookup(String videoId) async => YoutubeMeta(
    title: 'Video $videoId',
    channel: 'Studio',
    thumb: youtubeThumbUrl(videoId),
  );
  @override
  Future<void> saveVideo(YoutubeVideo video) async {
    videos[video.id] = video;
    _emit();
  }

  @override
  Future<void> deleteVideo(String id) async {
    videos.remove(id);
    _emit();
  }

  @override
  Stream<List<MusicRoom>> watchRooms() => _watch(
    () => [for (final e in rooms.entries) ?MusicRoom.fromMap(e.key, e.value)],
  );
  @override
  Future<String> createRoom(String name, RoomMember host) async {
    rooms['r'] = {
      'name': name,
      'host': host.id,
      'created_at': clock,
      'members': {
        host.id: {'name': host.name, 'joined': clock, 'seen': clock},
      },
    };
    _emit();
    return 'r';
  }

  @override
  Future<void> enterRoom(String roomId, RoomMember member) async {
    final members = rooms[roomId]!['members'] as Map<String, Object?>;
    members[member.id] = {
      'name': member.name,
      'joined': member.joinedAt,
      'seen': clock,
    };
    _emit();
  }

  @override
  Future<void> heartbeat(String roomId, String memberId) async {}
  @override
  Future<void> leaveRoom(String roomId, String memberId) async {
    final room = rooms[roomId];
    if (room == null) return;
    (room['members'] as Map).remove(memberId);
    _emit();
  }

  @override
  Future<void> setHost(String roomId, String memberId) async {
    rooms[roomId]!['host'] = memberId;
    _emit();
  }

  @override
  Future<void> setPlayback(String roomId, RoomPlayback playback) async {
    rooms[roomId]!['playback'] = playback.toMap(clock);
    _emit();
  }

  @override
  Future<void> closeRoom(String roomId, String memberId) async {
    rooms.remove(roomId);
    _emit();
  }

  @override
  void dispose() {}
}
