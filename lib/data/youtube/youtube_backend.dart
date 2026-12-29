import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../domain/models/music.dart';
import '../../domain/models/youtube.dart';
import '../chat/chat_directory.dart' show chatDatabaseUrl;

class YoutubeMeta {
  const YoutubeMeta({required this.title, this.channel = '', this.thumb = ''});

  final String title;
  final String channel;
  final String thumb;
}

abstract class YoutubeBackend {
  int now();
  Stream<bool> watchConnection();
  Stream<List<YoutubeVideo>> watchVideos();
  Future<YoutubeMeta> lookup(String videoId);
  Future<void> saveVideo(YoutubeVideo video);
  Future<void> deleteVideo(String id);

  Stream<List<MusicRoom>> watchRooms();
  Future<String> createRoom(String name, RoomMember host);
  Future<void> enterRoom(String roomId, RoomMember member);
  Future<void> heartbeat(String roomId, String memberId);
  Future<void> leaveRoom(String roomId, String memberId);
  Future<void> setHost(String roomId, String memberId);
  Future<void> setPlayback(String roomId, RoomPlayback playback);
  Future<void> closeRoom(String roomId, String memberId);
  void dispose();
}

class FirebaseYoutubeBackend implements YoutubeBackend {
  FirebaseYoutubeBackend({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;
  final _db = FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL: chatDatabaseUrl,
  );
  late final StreamSubscription<DatabaseEvent> _offsetWatch = _db
      .ref('.info/serverTimeOffset')
      .onValue
      .listen((event) {
        final value = event.snapshot.value;
        if (value is num) _offset = value.round();
      });
  int _offset = 0;

  CollectionReference<Map<String, dynamic>> get _videos =>
      FirebaseFirestore.instance.collection('youtube_videos');
  DatabaseReference get _rooms => _db.ref('video/rooms');
  DatabaseReference _member(String room, String id) =>
      _rooms.child('$room/members/$id');

  @override
  int now() => DateTime.now().millisecondsSinceEpoch + _offset;

  @override
  void dispose() {
    _offsetWatch.cancel();
    _client.close();
  }

  @override
  Stream<bool> watchConnection() => _db
      .ref('.info/connected')
      .onValue
      .map((event) => event.snapshot.value == true);

  @override
  Stream<List<YoutubeVideo>> watchVideos() => _videos.snapshots().map(
    (snap) =>
        [for (final doc in snap.docs) ?YoutubeVideo.fromMap(doc.id, doc.data())]
          ..sort((a, b) => b.addedAt.compareTo(a.addedAt)),
  );

  @override
  Future<YoutubeMeta> lookup(String videoId) async {
    final uri = Uri.https('www.youtube.com', '/oembed', {
      'url': youtubeWatchUrl(videoId),
      'format': 'json',
    });
    final response = await _client.get(uri).timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      throw StateError('YouTube answered ${response.statusCode}');
    }
    final map = jsonDecode(response.body);
    if (map is! Map) throw const FormatException('YouTube details were empty');
    return YoutubeMeta(
      title: map['title']?.toString() ?? '',
      channel: map['author_name']?.toString() ?? '',
      thumb: map['thumbnail_url']?.toString() ?? '',
    );
  }

  @override
  Future<void> saveVideo(YoutubeVideo video) =>
      _videos.doc(video.id).set(video.toMap());

  @override
  Future<void> deleteVideo(String id) => _videos.doc(id).delete();

  @override
  Stream<List<MusicRoom>> watchRooms() => _rooms.onValue.map((event) {
    final raw = event.snapshot.value;
    if (raw is! Map) return <MusicRoom>[];
    return [
      for (final entry in raw.entries)
        ?MusicRoom.fromMap(entry.key.toString(), entry.value),
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  });

  Map<String, Object?> _presence(RoomMember member) => {
    'name': member.name,
    'joined': member.joinedAt,
    'seen': ServerValue.timestamp,
  };

  @override
  Future<String> createRoom(String name, RoomMember host) async {
    final ref = _rooms.push();
    final member = ref.child('members/${host.id}');
    await member.onDisconnect().remove();
    await ref.set({
      'name': name,
      'host': host.id,
      'created_at': ServerValue.timestamp,
      'members': {host.id: _presence(host)},
    });
    // Writing the room can clear the disconnect hook, so set it again.
    await member.onDisconnect().remove();
    return ref.key!;
  }

  @override
  Future<void> enterRoom(String roomId, RoomMember member) async {
    final ref = _member(roomId, member.id);
    await ref.onDisconnect().remove();
    await ref.set(_presence(member));
  }

  @override
  Future<void> heartbeat(String roomId, String memberId) =>
      _member(roomId, memberId).update({'seen': ServerValue.timestamp});

  @override
  Future<void> leaveRoom(String roomId, String memberId) async {
    final ref = _member(roomId, memberId);
    try {
      await ref.onDisconnect().cancel();
    } on Object catch (cause) {
      debugPrint('Video room disconnect hook was not cleared: $cause');
    }
    await ref.remove();
  }

  @override
  Future<void> setHost(String roomId, String memberId) =>
      _rooms.child(roomId).update({'host': memberId});

  @override
  Future<void> setPlayback(String roomId, RoomPlayback playback) => _rooms
      .child('$roomId/playback')
      .set(playback.toMap(ServerValue.timestamp));

  @override
  Future<void> closeRoom(String roomId, String memberId) async {
    await _rooms.child(roomId).remove();
    try {
      await _member(roomId, memberId).onDisconnect().cancel();
    } on Object {
      // The room is already gone.
    }
  }
}
