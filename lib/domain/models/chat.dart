enum ChatKind { channel, private, direct }

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.roomId,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.at,
    required this.rev,
    this.mediaUrl = '',
    this.mediaName = '',
    this.threadId = '',
    this.replyCount = 0,
    this.lastReplyAt = 0,
    this.reactions = const {},
    this.deleted = false,
    this.hiddenForEveryone = false,
    this.deletedBy = '',
    this.deletedByName = '',
    this.edited = false,
    this.mediaId = '',
    this.mediaFileRoom = '',
    this.mediaSize = 0,
    this.system = false,
    this.starred = false,
    this.starFromName = '',
    this.starAt = 0,
    this.starRoom = '',
    this.starMessage = '',
    this.checked = false,
  });

  final String id;
  final String roomId;
  final String senderId;
  final String senderName;
  final String text;

  /// Server time the message was written. Messages are ordered by it.
  final int at;

  /// Server time of the latest change. Catch-up reads start from the highest one.
  final int rev;
  final String mediaUrl;
  final String mediaName;
  final String threadId;
  final int replyCount;
  final int lastReplyAt;

  /// Emoji to the employee ids that reacted with it.
  final Map<String, Set<String>> reactions;
  final bool deleted;

  /// Hidden for everyone without removing the message from the server.
  final bool hiddenForEveryone;

  /// Who deleted it for everyone. Empty on messages deleted before this
  /// was recorded.
  final String deletedBy;
  final String deletedByName;

  bool get removed => deleted || hiddenForEveryone;
  final bool edited;

  /// File kept in the Realtime Database under `chat/files/{room}/{mediaId}`.
  final String mediaId;

  /// Room where a forwarded file stored in the Realtime Database is kept.
  /// Empty when the file is stored under this message's own room.
  final String mediaFileRoom;
  final int mediaSize;

  String get mediaSourceRoom =>
      mediaFileRoom.isNotEmpty ? mediaFileRoom : roomId;

  /// A membership note such as "Vikrant added Anjali".
  final bool system;

  /// A message saved into My Notes from a star.
  final bool starred;

  /// Who sent the original starred message.
  final String starFromName;

  /// When the original starred message was sent.
  final int starAt;

  /// Room of the original starred message.
  final String starRoom;

  /// Id of the original starred message.
  final String starMessage;

  /// A note in My Notes marked done.
  final bool checked;

  String get starBody {
    if (text.trim().isNotEmpty) return text;
    if (mediaName.trim().isNotEmpty) return mediaName;
    return '';
  }

  bool get inThread => threadId.isNotEmpty;

  /// The same message with its content readable again. [hiddenForEveryone]
  /// keeps the record that it was deleted.
  ChatMessage revealed() => ChatMessage(
    id: id,
    roomId: roomId,
    senderId: senderId,
    senderName: senderName,
    text: text,
    at: at,
    rev: rev,
    mediaUrl: mediaUrl,
    mediaName: mediaName,
    threadId: threadId,
    replyCount: replyCount,
    lastReplyAt: lastReplyAt,
    reactions: reactions,
    hiddenForEveryone: true,
    deletedBy: deletedBy,
    deletedByName: deletedByName,
    edited: edited,
    mediaId: mediaId,
    mediaFileRoom: mediaFileRoom,
    mediaSize: mediaSize,
    system: system,
    starred: starred,
    starFromName: starFromName,
    starAt: starAt,
    starRoom: starRoom,
    starMessage: starMessage,
    checked: checked,
  );

  bool get hasMedia => (mediaUrl.isNotEmpty || mediaId.isNotEmpty) && !deleted;

  bool get isImage {
    final name = mediaName.toLowerCase();
    return hasMedia &&
        (name.endsWith('.png') ||
            name.endsWith('.jpg') ||
            name.endsWith('.jpeg') ||
            name.endsWith('.gif') ||
            name.endsWith('.webp'));
  }

  String get preview {
    if (deleted) return 'Message deleted';
    if (text.isNotEmpty) return text;
    if (mediaName.isNotEmpty) return mediaName;
    return 'File';
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'room_id': roomId,
    'sender_id': senderId,
    'sender_name': senderName,
    'text': text,
    'at': at,
    'rev': rev,
    'media_url': mediaUrl,
    'media_name': mediaName,
    'thread_id': threadId,
    'reply_count': replyCount,
    'last_reply_at': lastReplyAt,
    'reactions': {
      for (final entry in reactions.entries) entry.key: entry.value.toList(),
    },
    'deleted': deleted,
    'hidden_for_everyone': hiddenForEveryone,
    'deleted_by': deletedBy,
    'deleted_by_name': deletedByName,
    'edited': edited,
    'media_id': mediaId,
    'media_file_room': mediaFileRoom,
    'media_size': mediaSize,
    'system': system,
    'starred': starred,
    'star_from_name': starFromName,
    'star_at': starAt,
    'star_room': starRoom,
    'star_message': starMessage,
    'checked': checked,
  };

  static ChatMessage? fromJson(Map<String, dynamic> data, {String? roomId}) {
    final id = data['id']?.toString() ?? '';
    final sender = data['sender_id']?.toString().trim().toUpperCase() ?? '';
    if (id.isEmpty || sender.isEmpty) return null;
    final reactions = <String, Set<String>>{};
    final raw = data['reactions'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final who = entry.value;
        if (who is List && who.isNotEmpty) {
          reactions[entry.key.toString()] = {for (final id in who) '$id'};
        }
      }
    }
    return _build(id, data, roomId, sender, reactions);
  }

  /// Reads a Realtime Database node. Reactions arrive as code -> {id: true}.
  static ChatMessage? fromDatabase(
    String id,
    Object? value, {
    required String roomId,
  }) {
    if (value is! Map) return null;
    final data = Map<String, dynamic>.from(value);
    final sender = data['sender_id']?.toString().trim().toUpperCase() ?? '';
    if (id.isEmpty || sender.isEmpty) return null;
    final reactions = <String, Set<String>>{};
    final raw = data['reactions'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final who = entry.value;
        if (who is! Map || who.isEmpty) continue;
        reactions[emojiFromKey(entry.key.toString())] = {
          for (final member in who.keys) member.toString(),
        };
      }
    }
    return _build(id, data, roomId, sender, reactions);
  }

  static ChatMessage _build(
    String id,
    Map<String, dynamic> data,
    String? roomId,
    String sender,
    Map<String, Set<String>> reactions,
  ) {
    return ChatMessage(
      id: id,
      roomId: roomId ?? data['room_id']?.toString() ?? '',
      senderId: sender,
      senderName: data['sender_name']?.toString() ?? '',
      text: data['text']?.toString() ?? '',
      at: _int(data['at']),
      rev: _int(data['rev']),
      mediaUrl: data['media_url']?.toString() ?? '',
      mediaName: data['media_name']?.toString() ?? '',
      threadId: data['thread_id']?.toString() ?? '',
      replyCount: _int(data['reply_count']),
      lastReplyAt: _int(data['last_reply_at']),
      reactions: reactions,
      deleted: data['deleted'] == true || data['deleted'] == 1,
      hiddenForEveryone:
          data['hidden_for_everyone'] == true ||
          data['hidden_for_everyone'] == 1,
      deletedBy: data['deleted_by']?.toString().trim().toUpperCase() ?? '',
      deletedByName: data['deleted_by_name']?.toString().trim() ?? '',
      edited: data['edited'] == true || data['edited'] == 1,
      mediaId: data['media_id']?.toString() ?? '',
      mediaFileRoom: data['media_file_room']?.toString() ?? '',
      mediaSize: _int(data['media_size']),
      system: data['system'] == true || data['system'] == 1,
      starred: data['starred'] == true || data['starred'] == 1,
      starFromName: data['star_from_name']?.toString() ?? '',
      starAt: _int(data['star_at']),
      starRoom: data['star_room']?.toString() ?? '',
      starMessage: data['star_message']?.toString() ?? '',
      checked: data['checked'] == true || data['checked'] == 1,
    );
  }
}

class ChatRoom {
  const ChatRoom({
    required this.id,
    required this.kind,
    required this.name,
    this.peerId = '',
    this.topic = '',
    this.lastText = '',
    this.lastRev = 0,
    this.lastSender = '',
    this.lastSenderName = '',
    this.threadText = '',
    this.threadRev = 0,
    this.threadSender = '',
    this.threadSenderName = '',
  });

  final String id;
  final ChatKind kind;

  /// Channel name, or the other person's name in a direct message.
  final String name;
  final String peerId;
  final String topic;
  final String lastText;
  final int lastRev;
  final String lastSender;
  final String lastSenderName;

  /// Latest thread reply. Kept apart so the room preview stays on the main message.
  final String threadText;
  final int threadRev;
  final String threadSender;
  final String threadSenderName;

  /// Server time of the latest message or thread reply.
  int get latestRev => threadRev > lastRev ? threadRev : lastRev;

  bool get isChannel => kind != ChatKind.direct;

  bool get isPrivate => kind == ChatKind.private;

  String get title => kind == ChatKind.channel ? '# $name' : name;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'name': name,
    'peer_id': peerId,
    'topic': topic,
    'last_text': lastText,
    'last_rev': lastRev,
    'last_sender': lastSender,
    'last_sender_name': lastSenderName,
    'thread_text': threadText,
    'thread_rev': threadRev,
    'thread_sender': threadSender,
    'thread_sender_name': threadSenderName,
  };

  static ChatRoom? fromJson(Map<String, dynamic> data) {
    final id = data['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final kind = ChatKind.values.firstWhere(
      (item) => item.name == data['kind'],
      orElse: () => ChatKind.channel,
    );
    if (kind == ChatKind.direct && isNotesRoomId(id)) {
      return _build(id, kind, {...data, 'name': notesTitle});
    }
    return _build(id, kind, data);
  }

  static ChatRoom? fromChannel(String id, Object? value) {
    if (value is! Map || id.isEmpty) return null;
    return _build(id, ChatKind.channel, Map<String, dynamic>.from(value));
  }

  static ChatRoom? fromInbox(String id, Object? value) {
    if (value is! Map || id.isEmpty) return null;
    final data = Map<String, dynamic>.from(value);
    if (data['kind'] == ChatKind.private.name) {
      return _build(id, ChatKind.private, data);
    }
    final peer = data['peer_id']?.toString() ?? '';
    final notes =
        isNotesRoomId(id) || (peer.isNotEmpty && id == notesRoomId(peer));
    return _build(id, ChatKind.direct, {
      ...data,
      'name': notes ? notesTitle : data['peer_name'] ?? data['name'],
    });
  }

  static ChatRoom _build(String id, ChatKind kind, Map<String, dynamic> data) {
    return ChatRoom(
      id: id,
      kind: kind,
      name: data['name']?.toString() ?? '',
      peerId: data['peer_id']?.toString().trim().toUpperCase() ?? '',
      topic: data['topic']?.toString() ?? '',
      lastText: data['last_text']?.toString() ?? '',
      lastRev: _int(data['last_rev']),
      lastSender: data['last_sender']?.toString().trim().toUpperCase() ?? '',
      lastSenderName: data['last_sender_name']?.toString() ?? '',
      threadText: data['thread_text']?.toString() ?? '',
      threadRev: _int(data['thread_rev']),
      threadSender:
          data['thread_sender']?.toString().trim().toUpperCase() ?? '',
      threadSenderName: data['thread_sender_name']?.toString() ?? '',
    );
  }
}

/// Realtime Database keys cannot hold `. $ # [ ] /`, so ids are cleaned first.
String chatKey(String raw) =>
    raw.trim().toUpperCase().replaceAll(RegExp(r'[.$#\[\]/]'), '_');

String directRoomId(String a, String b) {
  final left = chatKey(a);
  final right = chatKey(b);
  if (left.compareTo(right) <= 0) return 'dm_${left}__$right';
  return 'dm_${right}__$left';
}

/// Title of the private chat a person keeps with themselves.
const notesTitle = 'My Notes (You)';

String notesRoomId(String employeeId) => directRoomId(employeeId, employeeId);

/// A direct room whose two sides are the same person.
bool isNotesRoomId(String roomId) {
  if (!roomId.startsWith('dm_')) return false;
  final parts = roomId.substring(3).split('__');
  return parts.length == 2 && parts[0].isNotEmpty && parts[0] == parts[1];
}

String channelSlug(String raw) {
  final slug = raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.length > 40 ? slug.substring(0, 40) : slug;
}

String emojiKey(String emoji) =>
    emoji.runes.map((rune) => rune.toRadixString(16)).join('-');

String emojiFromKey(String key) {
  try {
    return String.fromCharCodes(
      key.split('-').map((part) => int.parse(part, radix: 16)),
    );
  } on FormatException {
    return key;
  }
}

int _int(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;
