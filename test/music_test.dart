import 'dart:async';
import 'dart:io';

import 'package:alpha_wmt/data/music/audio_engine.dart';
import 'package:alpha_wmt/data/music/music_backend.dart';
import 'package:alpha_wmt/data/music/music_controller.dart';
import 'package:alpha_wmt/data/music/song_cache.dart';
import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:alpha_wmt/ui/features/tools/music_bar.dart';
import 'package:alpha_wmt/data/youtube/youtube_controller.dart';
import 'package:alpha_wmt/ui/features/tools/tools_view.dart';

import 'youtube_fakes.dart';

import 'package:alpha_wmt/domain/models/music.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song song(String id) => Song(
  id: id,
  title: 'Song $id',
  url: 'https://example.com/$id.mp3',
  extension: 'mp3',
  durationMs: 200000,
  size: 10,
  uploaderId: 'A',
  uploaderName: 'Asha',
);

class FakeEngine implements AudioEngine {
  final moves = StreamController<Duration>.broadcast();
  final ends = StreamController<void>.broadcast();
  String? source;
  bool local = false;
  bool on = false;
  Duration at = Duration.zero;

  @override
  Stream<Duration> get positions => moves.stream;
  @override
  Stream<void> get completions => ends.stream;
  @override
  Future<Duration?> load(
    String source, {
    required bool local,
    String? mime,
  }) async {
    this.source = source;
    this.local = local;
    at = Duration.zero;
    return const Duration(minutes: 3, seconds: 20);
  }

  @override
  Future<void> play() async => on = true;
  @override
  Future<void> pause() async => on = false;
  @override
  Future<void> seek(Duration to) async => at = to;
  @override
  Future<void> stop() async => on = false;
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> dispose() async => on = false;
}

class FakeBackend implements MusicBackend {
  int clock = 1000000;
  final songs = [song('1'), song('2'), song('3')];
  final playlists = <String, Playlist>{};
  final rooms = <String, Map<String, Object?>>{};
  final _changes = StreamController<void>.broadcast();
  var _n = 0;

  Stream<T> _watch<T>(T Function() read) async* {
    yield read();
    yield* _changes.stream.map((_) => read());
  }

  void _emit() => _changes.add(null);
  Map<String, Object?> _members(String id) =>
      rooms[id]!['members'] as Map<String, Object?>;
  Map<String, Object?> _member(RoomMember m) => {
    'name': m.name,
    'joined': m.joinedAt,
    'seen': clock,
  };

  @override
  int now() => clock;
  @override
  Stream<bool> watchConnection() => Stream.value(true);
  @override
  Stream<List<Song>> watchSongs() => _watch(() => [...songs]);
  @override
  Future<void> uploadSong(Song d, String p, void Function(double) f) async {}
  @override
  Future<void> deleteSong(Song song) async {
    songs.removeWhere((s) => s.id == song.id);
    _emit();
  }

  @override
  Stream<List<Playlist>> watchPlaylists() =>
      _watch(() => playlists.values.toList());
  @override
  String newPlaylistId() => 'p${_n++}';
  @override
  Future<void> savePlaylist(Playlist playlist) async {
    playlists[playlist.id] = playlist;
    _emit();
  }

  @override
  Future<void> deletePlaylist(String id) async {
    playlists.remove(id);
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
      'members': <String, Object?>{host.id: _member(host)},
    };
    _emit();
    return 'r';
  }

  @override
  Future<void> enterRoom(String roomId, RoomMember member) async {
    _members(roomId)[member.id] = _member(member);
    _emit();
  }

  @override
  Future<void> heartbeat(String roomId, String memberId) async {}
  @override
  Future<void> leaveRoom(String roomId, String memberId) async {
    _members(roomId).remove(memberId);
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
  Future<void> setQueue(String roomId, List<String> queue) async {
    (rooms[roomId]!['playback'] as Map)['queue'] = queue;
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

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 80));

void main() {
  late Directory dir;
  late FakeBackend backend;
  var downloads = 0;

  SongCache cache({int limit = 1000}) => SongCache(
    folder: () async => dir,
    limitBytes: limit,
    client: MockClient((_) async {
      downloads++;
      return http.Response.bytes(List.filled(10, 7), 200);
    }),
  );

  (MusicController, FakeEngine) user(String id) {
    final engine = FakeEngine();
    final music = MusicController(
      meId: id,
      myName: 'User $id',
      backend: () => backend,
      engine: () => engine,
      cache: SongCache(
        folder: () async => Directory('${dir.path}/$id'),
        client: MockClient(
          (_) async => http.Response.bytes(List.filled(10, 7), 200),
        ),
      ),
      handoverDelay: const Duration(milliseconds: 20),
    )..start();
    addTearDown(music.dispose);
    return (music, engine);
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('music');
    backend = FakeBackend();
    downloads = 0;
  });
  tearDown(() async {
    await settle();
    dir.deleteSync(recursive: true);
  });

  test('cache reuses songs and drops the oldest', () async {
    final store = cache(limit: 20);
    final first = await store.save(song('1'));
    await store.save(song('1'));
    expect(downloads, 1);
    await File(first!).setLastModified(DateTime(2020));
    await store.save(song('2'));
    await store.save(song('3'));
    expect(await store.find(song('1')), isNull);
    expect(await store.find(song('2')), isNotNull);
    expect(store.bytes, 20);
    await store.clear();
    expect(store.bytes, 0);
  });

  test('solo playback streams once, then plays from cache', () async {
    final (music, engine) = user('A');
    await settle();
    await music.play('1', ['1', '2']);
    expect(engine.local, isFalse);
    await settle();
    engine.ends.add(null);
    await settle();
    expect(music.current!.id, '2');
    expect(engine.local, isTrue);
    await music.play('1', ['1', '2']);
    expect(engine.local, isTrue);
    await music.toggle();
    expect(engine.on, isFalse);
  });

  test('only an admin or the uploader can remove a song', () async {
    final (other, _) = user('B');
    final (owner, _) = user('A');
    await settle();
    await other.deleteSong(song('1'));
    expect(backend.songs, hasLength(3));
    await owner.deleteSong(song('1'));
    await other.deleteSong(song('2'), isAdmin: true);
    expect(backend.songs.map((s) => s.id), ['3']);
  });

  test('only an admin or the creator can change a playlist', () async {
    final (other, _) = user('B');
    final (owner, _) = user('A');
    await settle();
    final playlist = owner.createPlaylist('Focus', songs: ['1']);
    await settle();
    other.savePlaylist(playlist.copyWith(name: 'Taken'));
    await other.deletePlaylist(playlist);
    expect(backend.playlists[playlist.id]!.name, 'Focus');
    owner.savePlaylist(playlist.copyWith(name: 'Work'));
    await other.deletePlaylist(playlist, isAdmin: true);
    await settle();
    expect(backend.playlists, isEmpty);
    expect(backend.songs, hasLength(3));
  });

  test('room position and host handover rules', () {
    const state = RoomPlayback(playing: true, positionMs: 1000, at: 5000);
    expect(state.positionAt(8000), 4000);
    const room = MusicRoom(
      id: 'r',
      name: 'R',
      hostId: 'A',
      members: [
        RoomMember(id: 'C', name: 'C', joinedAt: 3, seenAt: 500000),
        RoomMember(id: 'B', name: 'B', joinedAt: 2, seenAt: 500000),
        RoomMember(id: 'A', name: 'A', joinedAt: 1, seenAt: 0),
      ],
    );
    expect(room.hostAt(500000), 'B');
    expect(room.hostAt(2000000), isNull);
  });

  test('listeners follow the host and take over', () async {
    final (host, _) = user('A');
    final (guest, engine) = user('B');
    await settle();
    await host.createRoom('Chill');
    await settle();
    await host.play('1', ['1', '2']);
    await settle();
    backend.clock += 30000;

    await guest.joinRoom('r');
    await settle();
    expect(guest.current!.id, '1');
    expect(engine.at, const Duration(seconds: 30));

    await guest.play('2', ['2']);
    expect(guest.error, isNotNull);
    guest.clearError();

    await host.play('2', ['1', '2']);
    await settle();
    expect(guest.current!.id, '2');

    backend.clock += 10000;
    engine.moves.add(const Duration(seconds: 2));
    await settle();
    expect(engine.at, const Duration(seconds: 10));

    await host.play('1', ['1', '2']);
    await settle();
    await host.next();
    await settle();
    expect(guest.current!.id, '2');
    expect(engine.on, isTrue);

    await guest.seek(const Duration(seconds: 90));
    await guest.previous();
    await guest.toggle();
    await settle();
    expect(guest.room!.playback.songId, '2');
    expect(guest.room!.playback.positionMs, 0);
    expect(engine.on, isTrue);
    guest.setVolume(0.3);
    expect(guest.volume, 0.3);

    await host.toggle();
    await settle();
    expect(engine.on, isFalse);

    await guest.leaveRoom();
    await settle();
    expect(guest.current, isNull);
    expect(backend.rooms, isNotEmpty);
    await host.leaveRoom();
    expect(backend.rooms, isEmpty);
  });

  test('the next listener takes over when the host drops off', () async {
    final (guest, _) = user('B');
    await backend.createRoom(
      'Chill',
      RoomMember(id: 'A', name: 'A', joinedAt: 1, seenAt: backend.clock),
    );
    await settle();
    await guest.joinRoom('r');
    await settle();
    expect(guest.isHost, isFalse);
    await backend.leaveRoom('r', 'A');
    await settle();
    expect(guest.isHost, isTrue);
  });

  test('leaving hands the room to the next listener', () async {
    final (host, _) = user('A');
    final (guest, _) = user('B');
    await settle();
    await host.createRoom('Chill');
    await settle();
    await guest.joinRoom('r');
    await settle();
    await host.leaveRoom();
    await settle();
    expect(guest.isHost, isTrue);
    await guest.closeRoom();
    await settle();
    expect(host.rooms, isEmpty);
  });

  testWidgets('tools pages render and playback survives navigation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(880, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final music = MusicController(
      meId: 'A',
      myName: 'Asha',
      backend: () => backend,
      engine: FakeEngine.new,
      cache: SongCache(folder: () async => throw const FileSystemException()),
    );
    final videos = YoutubeController(
      meId: 'A',
      myName: 'Asha',
      backend: FakeYoutubeBackend.new,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAlphaTheme(),
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: ToolsView(music: music, videos: videos, isAdmin: false),
              ),
              MusicBar(music: music, onOpen: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Check net speed'));
    await tester.pump();
    expect(find.text('Start'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.tap(find.text('Play songs together'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Remove song').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Song 3'), findsNothing);

    await tester.tap(find.text('Song 1'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Pause'), findsOneWidget);
    expect(tester.widget<Icon>(find.byIcon(Icons.pause)).color, Colors.black);

    await tester.tap(find.text('Playlists'));
    await tester.pump();
    await tester.tap(find.text('New playlist'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Focus');
    await tester.pump();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(backend.playlists.values.single.name, 'Focus');
    expect(find.byTooltip('Rename'), findsOneWidget);
    expect(find.byTooltip('Delete playlist'), findsOneWidget);
    await tester.tap(find.text('Add songs'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Song 1'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Song 2'));
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Drag to move'), findsNWidgets(2));

    await tester.tap(find.text('Rooms'));
    await tester.pump();
    await tester.tap(find.text('Create room'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('HOST'), findsOneWidget);
    expect(find.text('Pick a song'), findsNothing);
    await tester.tap(find.text('Song 1'));
    await tester.pumpAndSettle();
    expect(music.room!.playback.songId, '1');
    await tester.tap(find.text('Up next · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Song 2'), findsOneWidget);
    expect(find.byTooltip('Drag to move'), findsOneWidget);
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(music.inRoom, isFalse);
    expect(find.text('Leave'), findsNothing);

    await tester.tap(find.text('Rooms'));
    await tester.pump();
    await tester.tap(find.text('Create room'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(music.inRoom, isTrue);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(music.inRoom, isTrue);
    expect(find.byTooltip('Leave room'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    music.dispose();
    videos.dispose();
    await tester.pump();
  });
}
