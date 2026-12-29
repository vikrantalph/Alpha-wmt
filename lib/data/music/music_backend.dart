import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import '../../domain/models/music.dart';
import '../chat/chat_directory.dart' show chatDatabaseUrl;

abstract class MusicBackend {
  /// Server time in milliseconds.
  int now();
  Stream<bool> watchConnection();

  Stream<List<Song>> watchSongs();
  Future<void> uploadSong(
    Song draft,
    String path,
    void Function(double progress) onProgress,
  );
  Future<void> deleteSong(Song song);

  Stream<List<Playlist>> watchPlaylists();
  String newPlaylistId();
  Future<void> savePlaylist(Playlist playlist);
  Future<void> deletePlaylist(String id);

  Stream<List<MusicRoom>> watchRooms();
  Future<String> createRoom(String name, RoomMember host);
  Future<void> enterRoom(String roomId, RoomMember member);
  Future<void> heartbeat(String roomId, String memberId);
  Future<void> leaveRoom(String roomId, String memberId);
  Future<void> setHost(String roomId, String memberId);
  Future<void> setPlayback(String roomId, RoomPlayback playback);
  Future<void> setQueue(String roomId, List<String> queue);

  /// Deletes the room. [memberId] is the person closing it.
  Future<void> closeRoom(String roomId, String memberId);
  void dispose();
}

class FirebaseMusicBackend implements MusicBackend {
  FirebaseMusicBackend() {
    _offsetWatch = _db.ref('.info/serverTimeOffset').onValue.listen((event) {
      final value = event.snapshot.value;
      if (value is num) _offset = value.round();
    });
  }

  final _db = FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL: chatDatabaseUrl,
  );
  late final StreamSubscription<DatabaseEvent> _offsetWatch;
  int _offset = 0;

  CollectionReference<Map<String, dynamic>> get _songs =>
      FirebaseFirestore.instance.collection('music_songs');
  CollectionReference<Map<String, dynamic>> get _playlists =>
      FirebaseFirestore.instance.collection('music_playlists');
  DatabaseReference get _rooms => _db.ref('music/rooms');
  DatabaseReference _member(String room, String id) =>
      _rooms.child('$room/members/$id');

  @override
  int now() => DateTime.now().millisecondsSinceEpoch + _offset;

  @override
  void dispose() => _offsetWatch.cancel();

  @override
  Stream<bool> watchConnection() => _db
      .ref('.info/connected')
      .onValue
      .map((event) => event.snapshot.value == true);

  @override
  Stream<List<Song>> watchSongs() => _songs.snapshots().map(
    (snap) =>
        [for (final doc in snap.docs) ?Song.fromMap(doc.id, doc.data())]
          ..sort((a, b) => b.addedAt.compareTo(a.addedAt)),
  );

  @override
  Future<void> uploadSong(
    Song draft,
    String path,
    void Function(double progress) onProgress,
  ) async {
    final doc = _songs.doc();
    final ref = FirebaseStorage.instance.ref(
      'music/${doc.id}.${draft.extension}',
    );
    final task = ref.putFile(
      File(path),
      SettableMetadata(contentType: draft.mimeType),
    );
    final watch = task.snapshotEvents.listen((snap) {
      if (snap.totalBytes > 0) {
        onProgress(snap.bytesTransferred / snap.totalBytes);
      }
    }, onError: (Object _) {});
    try {
      await task;
    } finally {
      await watch.cancel();
    }
    await doc.set({...draft.toMap(), 'url': await ref.getDownloadURL()});
  }

  @override
  Future<void> deleteSong(Song song) async {
    await _songs.doc(song.id).delete();
    try {
      await FirebaseStorage.instance.refFromURL(song.url).delete();
    } on Object catch (error) {
      debugPrint('Song file was not deleted: $error');
    }
  }

  @override
  Stream<List<Playlist>> watchPlaylists() => _playlists.snapshots().map(
    (snap) =>
        [for (final doc in snap.docs) ?Playlist.fromMap(doc.id, doc.data())]
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
  );

  @override
  String newPlaylistId() => _playlists.doc().id;

  @override
  Future<void> savePlaylist(Playlist playlist) =>
      _playlists.doc(playlist.id).set({
        'owner': playlist.ownerId,
        'owner_name': playlist.ownerName,
        'name': playlist.name,
        'songs': playlist.songIds,
        'created_at': playlist.createdAt,
      });

  @override
  Future<void> deletePlaylist(String id) => _playlists.doc(id).delete();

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
      debugPrint('Room disconnect hook was not cleared: $cause');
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
  Future<void> setQueue(String roomId, List<String> queue) =>
      _rooms.child('$roomId/playback').update({'queue': queue});

  @override
  Future<void> closeRoom(String roomId, String memberId) async {
    await _rooms.child(roomId).remove();
    try {
      await _member(roomId, memberId).onDisconnect().cancel();
    } on Object catch (cause) {
      debugPrint('Room cleanup hook was not cleared: $cause');
    }
  }
}
