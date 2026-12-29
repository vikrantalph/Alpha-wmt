/// Audio types both macOS and Windows can play.
const musicTypes = {
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'wav': 'audio/wav',
};

String musicExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

String musicTime(Duration value) {
  final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '${value.inMinutes}:$seconds';
}

int _int(Object? value) => value is num ? value.toInt() : 0;
String _text(Object? value) => value?.toString() ?? '';

List<String> _ids(Object? value) {
  final items = value is List
      ? value
      : value is Map
      ? value.values
      : const [];
  return [
    for (final item in items)
      if (item != null) item.toString(),
  ];
}

class Song {
  const Song({
    required this.id,
    required this.title,
    required this.url,
    required this.extension,
    this.artist = '',
    this.durationMs = 0,
    this.size = 0,
    this.uploaderId = '',
    this.uploaderName = '',
    this.addedAt = 0,
  });

  final String id;
  final String title;
  final String artist;
  final String url;
  final String extension;
  final int durationMs;
  final int size;
  final String uploaderId;
  final String uploaderName;
  final int addedAt;

  Duration get duration => Duration(milliseconds: durationMs);
  String? get mimeType => musicTypes[extension];

  bool matches(String query) {
    final text = '$title $artist $uploaderName'.toLowerCase();
    return query.toLowerCase().split(RegExp(r'\s+')).every(text.contains);
  }

  Map<String, Object?> toMap() => {
    'title': title,
    'artist': artist,
    'url': url,
    'ext': extension,
    'duration_ms': durationMs,
    'size': size,
    'uploader_id': uploaderId,
    'uploader_name': uploaderName,
    'added_at': addedAt,
  };

  static Song? fromMap(String id, Object? raw) {
    if (raw is! Map || _text(raw['url']).isEmpty) return null;
    return Song(
      id: id,
      title: _text(raw['title']),
      artist: _text(raw['artist']),
      url: _text(raw['url']),
      extension: _text(raw['ext']),
      durationMs: _int(raw['duration_ms']),
      size: _int(raw['size']),
      uploaderId: _text(raw['uploader_id']),
      uploaderName: _text(raw['uploader_name']),
      addedAt: _int(raw['added_at']),
    );
  }
}

class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    this.songIds = const [],
    this.createdAt = 0,
    this.ownerId = '',
    this.ownerName = '',
  });

  final String id;
  final String name;
  final List<String> songIds;
  final int createdAt;

  /// Who created the playlist.
  final String ownerId;
  final String ownerName;

  Playlist copyWith({String? name, List<String>? songIds}) => Playlist(
    id: id,
    name: name ?? this.name,
    songIds: songIds ?? this.songIds,
    createdAt: createdAt,
    ownerId: ownerId,
    ownerName: ownerName,
  );

  static Playlist? fromMap(String id, Object? raw) {
    if (raw is! Map) return null;
    return Playlist(
      id: id,
      name: _text(raw['name']),
      songIds: _ids(raw['songs']),
      createdAt: _int(raw['created_at']),
      ownerId: _text(raw['owner']),
      ownerName: _text(raw['owner_name']),
    );
  }
}

/// A listener silent for this long is treated as gone.
const roomStaleMs = 3 * 60 * 1000;

/// How far a listener may drift from the room before seeking.
const roomDriftMs = 1500;

class RoomMember {
  const RoomMember({
    required this.id,
    required this.name,
    required this.joinedAt,
    required this.seenAt,
  });

  final String id;
  final String name;
  final int joinedAt;
  final int seenAt;
}

/// What a room is playing. [at] is the server time when [positionMs] held.
class RoomPlayback {
  const RoomPlayback({
    this.songId = '',
    this.title = '',
    this.playing = false,
    this.positionMs = 0,
    this.at = 0,
    this.queue = const [],
  });

  final String songId;
  final String title;
  final bool playing;
  final int positionMs;
  final int at;
  final List<String> queue;

  int positionAt(int now) {
    if (!playing) return positionMs;
    final passed = now - at;
    return positionMs + (passed < 0 ? 0 : passed);
  }

  int get index => queue.indexOf(songId);

  String? get nextId {
    final i = index;
    return i >= 0 && i + 1 < queue.length ? queue[i + 1] : null;
  }

  String? get previousId {
    final i = index;
    return i > 0 ? queue[i - 1] : null;
  }

  bool sameAs(RoomPlayback other) =>
      songId == other.songId &&
      playing == other.playing &&
      positionMs == other.positionMs &&
      at == other.at;

  Map<String, Object?> toMap(Object stamp) => {
    'song': songId,
    'title': title,
    'playing': playing,
    'pos': positionMs,
    'at': stamp,
    if (queue.isNotEmpty) 'queue': queue,
  };

  static RoomPlayback fromMap(Object? raw) {
    if (raw is! Map) return const RoomPlayback();
    return RoomPlayback(
      songId: _text(raw['song']),
      title: _text(raw['title']),
      playing: raw['playing'] == true,
      positionMs: _int(raw['pos']),
      at: _int(raw['at']),
      queue: _ids(raw['queue']),
    );
  }
}

class MusicRoom {
  const MusicRoom({
    required this.id,
    required this.name,
    required this.hostId,
    this.createdAt = 0,
    this.members = const [],
    this.playback = const RoomPlayback(),
  });

  final String id;
  final String name;
  final String hostId;
  final int createdAt;
  final List<RoomMember> members;
  final RoomPlayback playback;

  /// Active listeners, earliest to join first.
  List<RoomMember> active(int now) =>
      [
        for (final member in members)
          if (now - member.seenAt <= roomStaleMs) member,
      ]..sort((a, b) {
        final order = a.joinedAt.compareTo(b.joinedAt);
        return order != 0 ? order : a.id.compareTo(b.id);
      });

  RoomMember? member(String id) {
    for (final member in members) {
      if (member.id == id) return member;
    }
    return null;
  }

  /// Who should host now: the current host while present, otherwise the
  /// listener who joined earliest.
  String? hostAt(int now) {
    final present = active(now);
    if (present.isEmpty) return null;
    if (present.any((member) => member.id == hostId)) return hostId;
    return present.first.id;
  }

  static MusicRoom? fromMap(String id, Object? raw) {
    if (raw is! Map || _text(raw['name']).isEmpty) return null;
    final members = raw['members'];
    return MusicRoom(
      id: id,
      name: _text(raw['name']),
      hostId: _text(raw['host']),
      createdAt: _int(raw['created_at']),
      playback: RoomPlayback.fromMap(raw['playback']),
      members: [
        if (members is Map)
          for (final entry in members.entries)
            if (entry.value is Map)
              RoomMember(
                id: entry.key.toString(),
                name: _text(entry.value['name']),
                joinedAt: _int(entry.value['joined']),
                seenAt: _int(entry.value['seen']),
              ),
      ],
    );
  }
}
