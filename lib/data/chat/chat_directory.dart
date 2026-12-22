import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

import '../../domain/models/chat.dart';
import '../notifications/chat_alerts.dart';
import '../notifications/notification_sender.dart';
import 'chat_files.dart';
import 'chat_media.dart';
import 'chat_store.dart';
import 'message_log.dart';

const chatDatabaseUrl =
    'https://thealphaagency-1e87c-default-rtdb.asia-southeast1.firebasedatabase.app';

const _page = 50;
const _maxFile = 1024 * 1024 * 1024;

/// Slack-style chat on the Realtime Database.
///
/// Layout under `chat/`:
/// * `channels/{id}` holds every public channel and its latest message.
/// * `inbox/{employee}/{room}` holds one person's direct messages and the
///   private channels they belong to.
/// * `rooms/{id}/members/{employee}` lists who is in a private channel.
/// * `messages/{room}/{pushId}` holds messages. Thread replies carry `thread_id`.
/// * `files/{room}/{id}` holds attachments, read only when shown.
/// * `presence/{employee}` is present while that person is online.
///
/// Each person keeps three listeners: channels, their inbox, and presence.
/// An open room adds one more that asks only for changes after the cached
/// watermark, so cached messages are never read again.
class ChatDirectory extends ChangeNotifier {
  ChatDirectory({required String meId, required this.meName})
    : me = chatKey(meId);

  final String me;
  final String meName;

  final Map<String, ChatRoom> _channels = {};

  /// Direct messages and private channels from this person's inbox.
  final Map<String, ChatRoom> _directs = {};
  final Map<String, int> _marks = {};
  final Map<String, int> _seenRev = {};
  final Set<String> online = {};

  /// Read mark of the open room from before it was opened.
  int _openedMark = 0;

  /// Threads opened since the room was opened.
  final Set<String> _readThreads = {};

  String? openId;
  ChatRoom? opened;

  /// Employee id to name for the open private channel.
  Map<String, String> members = const {};
  MessageLog log = MessageLog();
  String? threadId;
  bool sending = false;
  bool loadingOlder = false;
  bool ready = false;
  bool foreground = true;
  String? error;

  final List<StreamSubscription<Object?>> _subs = [];
  final List<StreamSubscription<Object?>> _roomSubs = [];
  Timer? _saveLog;
  Timer? _saveState;
  var _disposed = false;

  FirebaseDatabase get _db => FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL: chatDatabaseUrl,
  );

  DatabaseReference get _root => _db.ref('chat');

  DatabaseReference _messages(String roomId) =>
      _root.child('messages').child(roomId);

  List<ChatRoom> get channels =>
      [..._channels.values, ..._directs.values.where((room) => room.isPrivate)]
        ..sort((a, b) => a.name.compareTo(b.name));

  List<ChatRoom> get directs {
    final list = _directs.values.where((room) => !room.isPrivate).toList();
    final pending = opened;
    if (pending != null &&
        !pending.isChannel &&
        !_directs.containsKey(pending.id)) {
      list.add(pending);
    }
    return list..sort((a, b) => b.latestRev.compareTo(a.latestRev));
  }

  bool isUnread(ChatRoom room) {
    if (room.id == openId && foreground) return false;
    final mark = _marks[room.id] ?? 0;
    final message = room.lastSender != me && room.lastRev > mark;
    final reply = room.threadSender != me && room.threadRev > mark;
    return message || reply;
  }

  /// True when the newest unread activity in [room] is a thread reply.
  bool unreadInThread(ChatRoom room) {
    if (!isUnread(room)) return false;
    return room.threadSender != me &&
        room.threadRev > (_marks[room.id] ?? 0) &&
        room.threadRev >= room.lastRev;
  }

  /// True when a thread under [message] got replies since this room was last read.
  bool hasNewReplies(ChatMessage message) {
    if (message.replyCount == 0 || message.lastReplyAt == 0) return false;
    if (_readThreads.contains(message.id)) return false;
    return message.lastReplyAt > _openedMark;
  }

  int get unreadCount {
    var count = 0;
    for (final room in _channels.values) {
      if (isUnread(room)) count++;
    }
    for (final room in _directs.values) {
      if (isUnread(room)) count++;
    }
    return count;
  }

  ChatMessage? get threadParent {
    final id = threadId;
    return id == null ? null : log.byId(id);
  }

  Future<void> start() async {
    _hiddenForMe.addAll(await ChatStore.loadHidden(me));
    final state = await ChatStore.loadState(me);
    for (final room in state.rooms) {
      (room.kind == ChatKind.channel ? _channels : _directs)[room.id] = room;
      _seenRev[room.id] = room.latestRev;
    }
    _marks.addAll(state.marks);
    ready = true;
    _notify();

    final channels = _root.child('channels');
    _subs
      ..add(channels.onChildAdded.listen(_onChannel, onError: _readError))
      ..add(channels.onChildChanged.listen(_onChannel, onError: _readError))
      ..add(channels.onChildRemoved.listen(_onRemoved, onError: _readError));
    final inbox = _root.child('inbox').child(me);
    _subs
      ..add(inbox.onChildAdded.listen(_onDirect, onError: _readError))
      ..add(inbox.onChildChanged.listen(_onDirect, onError: _readError))
      ..add(inbox.onChildRemoved.listen(_onLeft, onError: _readError));
    final presence = _root.child('presence');
    _subs
      ..add(
        presence.onChildAdded.listen((event) {
          final key = event.snapshot.key;
          if (key != null && online.add(key)) _notify();
        }, onError: _readError),
      )
      ..add(
        presence.onChildRemoved.listen((event) {
          final key = event.snapshot.key;
          if (key != null && online.remove(key)) _notify();
        }, onError: _readError),
      )
      ..add(
        _db.ref('.info/connected').onValue.listen((event) async {
          if (event.snapshot.value != true) return;
          final mine = presence.child(me);
          try {
            await mine.onDisconnect().remove();
            await mine.set(true);
          } on Object catch (error, stack) {
            debugPrint('Presence was not set: $error\n$stack');
          }
        }, onError: _readError),
      );
    unawaited(_ensureGeneral());
  }

  Future<void> _ensureGeneral() async {
    try {
      final name = await _root.child('channels/general/name').get();
      if (name.exists) return;
      await _root.child('channels/general').update({
        'name': 'general',
        'topic': 'Everyone at The Alpha Agency.',
        'created_by': me,
        'created_at': ServerValue.timestamp,
      });
    } on Object catch (error, stack) {
      debugPrint('General channel was not checked: $error\n$stack');
    }
  }

  void _readError(Object error, StackTrace stack) {
    debugPrint('Chat was not read: $error\n$stack');
  }

  void _onChannel(DatabaseEvent event) {
    final room = ChatRoom.fromChannel(
      event.snapshot.key ?? '',
      event.snapshot.value,
    );
    if (room == null) return;
    _channels[room.id] = room;
    _arrived(room, changed: event.type == DatabaseEventType.childChanged);
  }

  void _onDirect(DatabaseEvent event) {
    final room = ChatRoom.fromInbox(
      event.snapshot.key ?? '',
      event.snapshot.value,
    );
    if (room == null) return;
    _directs[room.id] = room;
    _arrived(room, changed: event.type == DatabaseEventType.childChanged);
  }

  void _onRemoved(DatabaseEvent event) {
    final key = event.snapshot.key;
    if (key == null || _channels.remove(key) == null) return;
    if (openId == key) closeRoom();
    _queueState();
    _notify();
  }

  /// This person left or was removed from a private channel.
  void _onLeft(DatabaseEvent event) {
    final key = event.snapshot.key;
    if (key == null || _directs.remove(key) == null) return;
    if (openId == key) closeRoom();
    _queueState();
    _notify();
  }

  void _arrived(ChatRoom room, {required bool changed}) {
    final seen = _seenRev[room.id] ?? 0;
    final freshMessage = room.lastRev > seen;
    final freshReply = room.threadRev > seen && room.threadRev > room.lastRev;
    _seenRev[room.id] = room.latestRev;
    if (room.id == openId) {
      opened = room;
      if (foreground) _marks[room.id] = room.latestRev;
    }
    final quiet = room.id == openId && foreground;
    if (changed && !quiet) {
      if (freshReply && room.threadSender != me) {
        final body = room.threadText.trim();
        if (body.isNotEmpty) {
          final who = room.threadSenderName.trim();
          unawaited(
            ChatAlerts.show(
              title: '${room.title} · thread',
              body: room.isChannel && who.isNotEmpty ? '$who: $body' : body,
            ),
          );
        }
      } else if (freshMessage && room.lastSender != me) {
        final body = room.lastText.trim();
        if (body.isNotEmpty) {
          final who = room.lastSenderName.trim();
          unawaited(
            ChatAlerts.show(
              title: room.title,
              body: room.isChannel && who.isNotEmpty ? '$who: $body' : body,
            ),
          );
        }
      }
    }
    _queueState();
    _notify();
  }

  void setForeground(bool value) {
    if (foreground == value) return;
    foreground = value;
    final room = opened;
    if (value && room != null) _markRead(room);
    _notify();
  }

  Future<void> openRoom(ChatRoom room) async {
    if (openId == room.id) return;
    await _cancelRoom();
    openId = room.id;
    opened = room;
    threadId = null;
    error = null;
    members = const {};
    log = MessageLog();
    _openedMark = _marks[room.id] ?? 0;
    _readThreads.clear();
    _markRead(room);
    _notify();
    if (room.isPrivate) {
      _roomSubs.add(
        _root.child('rooms/${room.id}/members').onValue.listen((event) {
          if (openId != room.id) return;
          members = _membersOf(event.snapshot.value);
          _notify();
        }, onError: _readError),
      );
    }

    final cached = await ChatStore.loadLog(me, room.id);
    if (openId != room.id) return;
    log = cached;
    _notify();

    if (log.items.isEmpty) {
      try {
        final snap = await _messages(room.id)
            .orderByKey()
            .limitToLast(_page)
            .get();
        if (openId != room.id) return;
        var count = 0;
        for (final child in snap.children) {
          final message = ChatMessage.fromDatabase(
            child.key ?? '',
            child.value,
            roomId: room.id,
          );
          if (message == null) continue;
          log.upsert(message);
          count++;
        }
        log.hasOlder = count >= _page;
        _queueLog(room.id);
        _notify();
      } on Object catch (error, stack) {
        debugPrint('Messages were not read: $error\n$stack');
      }
    }
    if (openId != room.id) return;
    final changes = _messages(room.id)
        .orderByChild('rev')
        .startAt(log.watermark);
    _roomSubs
      ..add(changes.onChildAdded.listen((e) => _onMessage(room.id, e)))
      ..add(changes.onChildChanged.listen((e) => _onMessage(room.id, e)));
  }

  void _onMessage(String roomId, DatabaseEvent event) {
    if (openId != roomId) return;
    final message = ChatMessage.fromDatabase(
      event.snapshot.key ?? '',
      event.snapshot.value,
      roomId: roomId,
    );
    if (message == null) return;
    log.upsert(message);
    _queueLog(roomId);
    _notify();
  }

  Future<void> loadOlder() async {
    final roomId = openId;
    final oldest = log.oldestId;
    if (roomId == null || oldest == null || !log.hasOlder || loadingOlder) {
      return;
    }
    loadingOlder = true;
    _notify();
    try {
      final snap = await _messages(roomId)
          .orderByKey()
          .endBefore(oldest)
          .limitToLast(_page)
          .get();
      if (openId != roomId) return;
      var count = 0;
      for (final child in snap.children) {
        final message = ChatMessage.fromDatabase(
          child.key ?? '',
          child.value,
          roomId: roomId,
        );
        if (message == null) continue;
        log.upsert(message);
        count++;
      }
      log.hasOlder = count >= _page;
      _queueLog(roomId);
    } on Object catch (error, stack) {
      debugPrint('Older messages were not read: $error\n$stack');
    } finally {
      loadingOlder = false;
      _notify();
    }
  }

  Future<void> openThread(ChatMessage parent) async {
    threadId = parent.id;
    _readThreads.add(parent.id);
    _notify();
    if (log.thread(parent.id).length >= parent.replyCount) return;
    try {
      final snap = await _messages(parent.roomId)
          .orderByChild('thread_id')
          .equalTo(parent.id)
          .get();
      if (openId != parent.roomId) return;
      for (final child in snap.children) {
        final message = ChatMessage.fromDatabase(
          child.key ?? '',
          child.value,
          roomId: parent.roomId,
        );
        if (message != null) log.upsert(message);
      }
      _queueLog(parent.roomId);
      _notify();
    } on Object catch (error, stack) {
      debugPrint('Thread was not read: $error\n$stack');
    }
  }

  void closeThread() {
    threadId = null;
    _notify();
  }

  void closeRoom() {
    unawaited(_cancelRoom());
    openId = null;
    opened = null;
    threadId = null;
    members = const {};
    _notify();
  }

  Map<String, String> _membersOf(Object? value) {
    if (value is! Map) return const {};
    return {
      for (final entry in value.entries)
        entry.key.toString(): entry.value?.toString() ?? '',
    };
  }

  Future<Map<String, String>> _membersFor(ChatRoom room) async {
    if (room.id == openId && members.isNotEmpty) return members;
    final snap = await _root.child('rooms/${room.id}/members').get();
    return _membersOf(snap.value);
  }

  Future<void> startDirect({
    required String employeeId,
    required String name,
  }) async {
    final peer = chatKey(employeeId);
    if (peer.isEmpty || peer == me) return;
    final id = directRoomId(me, peer);
    final room =
        _directs[id] ??
        ChatRoom(id: id, kind: ChatKind.direct, name: name, peerId: peer);
    await openRoom(room);
  }

  /// Returns null when the channel is ready, or the reason it is not.
  ///
  /// A private channel is seen only by [invite] and the creator.
  Future<String?> createChannel({
    required String name,
    String topic = '',
    bool private = false,
    Map<String, String> invite = const {},
  }) async {
    final slug = channelSlug(name);
    if (slug.isEmpty) return 'Use letters or numbers.';
    if (private) return _createPrivate(slug, topic.trim(), invite);
    final id = slug;
    final existing = _channels[id];
    if (existing != null) {
      await openRoom(existing);
      return null;
    }
    try {
      await _root.child('channels').child(id).update({
        'name': id,
        'topic': topic.trim(),
        'created_by': me,
        'created_at': ServerValue.timestamp,
      });
    } on Object catch (error, stack) {
      debugPrint('Channel was not created: $error\n$stack');
      return 'The channel was not created.';
    }
    final room =
        _channels[id] ??
        ChatRoom(id: id, kind: ChatKind.channel, name: id, topic: topic);
    await openRoom(room);
    return null;
  }

  Future<String?> _createPrivate(
    String slug,
    String topic,
    Map<String, String> invite,
  ) async {
    final id = 'p_${slug}_${_root.push().key!.substring(1, 9).toLowerCase()}';
    final people = {
      me: meName,
      for (final entry in invite.entries) chatKey(entry.key): entry.value,
    };
    final room = ChatRoom(
      id: id,
      kind: ChatKind.private,
      name: slug,
      topic: topic,
    );
    final updates = <String, Object?>{
      'rooms/$id': {
        'name': slug,
        'topic': topic,
        'created_by': me,
        'created_at': ServerValue.timestamp,
        'members': people,
      },
      for (final member in people.keys)
        ..._inboxEntry(room, member, '$meName created this channel.'),
    };
    _systemNote(updates, id, '$meName created this private channel.');
    try {
      await _root.update(updates);
    } on Object catch (error, stack) {
      debugPrint('Private channel was not created: $error\n$stack');
      return 'The channel was not created.';
    }
    await openRoom(_directs[id] ?? room);
    return null;
  }

  Map<String, Object?> _inboxEntry(ChatRoom room, String member, String text) {
    final path = 'inbox/$member/${room.id}';
    return {
      '$path/kind': ChatKind.private.name,
      '$path/name': room.name,
      '$path/topic': room.topic,
      '$path/last_text': text,
      '$path/last_rev': ServerValue.timestamp,
      '$path/last_sender': me,
      '$path/last_sender_name': meName,
    };
  }

  void _systemNote(Map<String, Object?> updates, String roomId, String text) {
    final key = _messages(roomId).push().key!;
    updates['messages/$roomId/$key'] = {
      'sender_id': me,
      'sender_name': meName,
      'text': text,
      'system': true,
      'at': ServerValue.timestamp,
      'rev': ServerValue.timestamp,
      'thread_id': '',
      'deleted': false,
    };
  }

  /// Any member of a private channel can add people.
  Future<void> addMember({
    required String employeeId,
    required String name,
  }) async {
    final room = opened;
    final id = chatKey(employeeId);
    if (room == null || !room.isPrivate || id.isEmpty) return;
    await _guard('$name was not added.', () async {
      final current = await _membersFor(room);
      if (current.containsKey(id)) return;
      final note = '$meName added $name.';
      final updates = <String, Object?>{
        'rooms/${room.id}/members/$id': name,
        for (final member in {...current.keys, id})
          ..._inboxEntry(room, member, note),
      };
      _systemNote(updates, room.id, note);
      await _root.update(updates);
    }, block: false);
  }

  /// Any member of a private channel can remove anyone, including themselves.
  Future<void> removeMember(String employeeId) async {
    final room = opened;
    final id = chatKey(employeeId);
    if (room == null || !room.isPrivate || id.isEmpty) return;
    await _guard('The member was not removed.', () async {
      final current = await _membersFor(room);
      final name = current[id] ?? id;
      final note = id == me ? '$meName left.' : '$meName removed $name.';
      final updates = <String, Object?>{
        'rooms/${room.id}/members/$id': null,
        'inbox/$id/${room.id}': null,
        for (final member in current.keys)
          if (member != id) ..._inboxEntry(room, member, note),
      };
      _systemNote(updates, room.id, note);
      await _root.update(updates);
    }, block: false);
  }

  Future<void> sendText(String raw, {String? inThread}) async {
    // Keep Shift+Enter line breaks; only trim the outer edges.
    final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    final room = opened;
    if (room == null || text.isEmpty) return;
    await _guard('The message was not sent.', () {
      return _write(room: room, text: text, inThread: inThread);
    });
  }

  /// Copies [message] text and/or file into [target] as a new message from me.
  Future<void> forward(ChatMessage message, ChatRoom target) async {
    if (message.deleted || message.system) return;
    final text = message.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (text.trim().isEmpty && !message.hasMedia) return;
    await _guard('The message was not forwarded.', () async {
      var mediaUrl = '';
      var mediaName = '';
      var mediaId = '';
      var mediaFileRoom = '';
      var mediaSize = 0;
      if (message.hasMedia) {
        // Forward the file that was already stored. Do not upload it again.
        mediaName = message.mediaName;
        mediaSize = message.mediaSize;
        if (message.mediaUrl.isNotEmpty) {
          mediaUrl = message.mediaUrl;
        } else if (message.mediaId.isNotEmpty) {
          mediaId = message.mediaId;
          mediaFileRoom = message.mediaSourceRoom;
        } else {
          throw StateError('The file was not available to forward.');
        }
      }
      await _write(
        room: target,
        text: text.trim(),
        mediaUrl: mediaUrl,
        mediaName: mediaName,
        mediaId: mediaId,
        mediaFileRoom: mediaFileRoom,
        mediaSize: mediaSize,
      );
    });
  }

  /// Shows the size error and returns false when [bytes] is too large to send.
  bool acceptsFile(int bytes) {
    if (bytes <= _maxFile) return true;
    error = 'Files stay under 1 GB.';
    _notify();
    return false;
  }

  /// Files currently being prepared or uploaded to Firebase Storage.
  final List<ChatUpload> uploads = [];

  void refreshUploads() => _notify();

  /// Sends the file at [path] as one message through Firebase Storage.
  /// [caption] is shown under the file.
  Future<void> sendFile({
    required String name,
    required String path,
    String caption = '',
    String? inThread,
    int quality = 50,
  }) async {
    final room = opened;
    final source = File(path);
    if (room == null || !await source.exists()) return;
    final size = await source.length();
    if (size <= 0) return;
    if (!acceptsFile(size)) return;
    final text = caption.trim();
    final upload = ChatUpload(
      name: name,
      roomId: room.id,
      inThread: inThread ?? '',
    );
    uploads.add(upload);
    _notify();
    try {
      await _guard('The file was not sent.', () async {
        final key = _messages(room.id).push().key!;
        final prepared = await ChatMedia.prepareFile(
          name: name,
          path: path,
          quality: quality,
        );
        upload
          ..stage = 'Uploading'
          ..progress = 0;
        _notify();
        final url = await ChatMedia.upload(
          roomId: room.id,
          id: key,
          media: prepared,
          onProgress: (value) {
            upload.progress = value;
            _notify();
          },
        );
        upload.stage = 'Sending';
        _notify();
        final sentSize = await prepared.length();
        await ChatFiles.keepFile(
          ChatMessage(
            id: key,
            roomId: room.id,
            senderId: me,
            senderName: meName,
            text: text,
            at: 0,
            rev: 0,
            mediaUrl: url,
            mediaName: prepared.name,
          ),
          prepared,
        );
        await _write(
          room: room,
          key: key,
          text: text,
          mediaUrl: url,
          mediaName: prepared.name,
          mediaSize: sentSize,
          inThread: inThread,
        );
      }, block: false);
    } finally {
      uploads.remove(upload);
      _notify();
      if (path.contains(
        '${Platform.pathSeparator}chat_uploads${Platform.pathSeparator}',
      )) {
        try {
          if (await source.exists()) await source.delete();
        } on Object catch (error) {
          debugPrint('Temporary upload file was not removed: $error');
        }
      }
    }
  }

  Future<void> edit(ChatMessage message, String raw) async {
    final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    if (message.senderId != me || message.deleted || text.isEmpty) return;
    if (text == message.text) return;
    final path = 'messages/${message.roomId}/${message.id}';
    await _guard('The message was not edited.', () async {
      await _root.update({
        '$path/text': text,
        '$path/edited': true,
        '$path/rev': ServerValue.timestamp,
      });
      // Show "edited" immediately while the server rev catches up.
      log.upsert(
        ChatMessage(
          id: message.id,
          roomId: message.roomId,
          senderId: message.senderId,
          senderName: message.senderName,
          text: text,
          at: message.at,
          rev: message.rev + 1,
          mediaUrl: message.mediaUrl,
          mediaName: message.mediaName,
          threadId: message.threadId,
          replyCount: message.replyCount,
          lastReplyAt: message.lastReplyAt,
          reactions: message.reactions,
          deleted: message.deleted,
          hiddenForEveryone: message.hiddenForEveryone,
          edited: true,
          mediaId: message.mediaId,
          mediaSize: message.mediaSize,
          system: message.system,
        ),
      );
      _queueLog(message.roomId);
    }, block: false);
  }

  Future<void> react(ChatMessage message, String emoji) async {
    if (message.deleted) return;
    final mine = message.reactions[emoji]?.contains(me) ?? false;
    final path = 'messages/${message.roomId}/${message.id}';
    await _guard('The reaction was not saved.', () {
      return _root.update({
        '$path/reactions/${emojiKey(emoji)}/$me': mine ? null : true,
        '$path/rev': ServerValue.timestamp,
      });
    }, block: false);
  }

  final Set<String> _hiddenForMe = {};

  String _hiddenKey(ChatMessage message) => '${message.roomId}/${message.id}';

  /// Hidden messages stay on the server and are only left out of the view.
  bool isHidden(ChatMessage message) =>
      message.deleted ||
      message.hiddenForEveryone ||
      _hiddenForMe.contains(_hiddenKey(message));

  List<ChatMessage> get visibleTop => [
    for (final message in log.top)
      if (!isHidden(message)) message,
  ];

  List<ChatMessage> visibleThread(String parentId) => [
    for (final message in log.thread(parentId))
      if (!isHidden(message)) message,
  ];

  /// Hides [message] on this device only. The server copy is kept.
  Future<void> deleteForMe(ChatMessage message) async {
    _hiddenForMe.add(_hiddenKey(message));
    _notify();
    await ChatStore.saveHidden(me, _hiddenForMe);
  }

  /// Hides [message] for everyone by marking it. The message and its file
  /// stay on the server.
  Future<void> deleteForEveryone(ChatMessage message) async {
    final path = 'messages/${message.roomId}/${message.id}';
    await _guard('The message was not hidden.', () async {
      await _root.update({
        '$path/hidden_for_everyone': true,
        '$path/rev': ServerValue.timestamp,
      });
    }, block: false);
  }

  Future<void> delete(ChatMessage message) => deleteForEveryone(message);

  Future<void> _guard(
    String failure,
    Future<void> Function() work, {
    bool block = true,
  }) async {
    if (block) sending = true;
    error = null;
    _notify();
    try {
      await work();
    } on Object catch (error, stack) {
      debugPrint('$failure $error\n$stack');
      this.error = error is StateError ? error.message : failure;
    } finally {
      if (block) sending = false;
      _notify();
    }
  }

  /// Every summary node that shows this room's latest message.
  Map<String, Map<String, Object?>> _summaryPaths(ChatRoom room) {
    if (room.isPrivate) {
      return {
        for (final member in members.keys)
          'inbox/$member/${room.id}': {
            'kind': ChatKind.private.name,
            'name': room.name,
            'topic': room.topic,
          },
      };
    }
    if (room.isChannel) return {'channels/${room.id}': {}};
    return {
      'inbox/$me/${room.id}': {'peer_id': room.peerId, 'peer_name': room.name},
      'inbox/${room.peerId}/${room.id}': {'peer_id': me, 'peer_name': meName},
    };
  }

  Future<void> _write({
    required ChatRoom room,
    required String text,
    String? key,
    String mediaUrl = '',
    String mediaName = '',
    String mediaId = '',
    String mediaFileRoom = '',
    int mediaSize = 0,
    Map<String, Object?>? file,
    String? inThread,
  }) async {
    if (room.isPrivate && members.isEmpty) {
      members = await _membersFor(room);
    }
    final id = key ?? _messages(room.id).push().key!;
    final thread = inThread ?? '';
    final updates = <String, Object?>{
      'messages/${room.id}/$id': {
        'sender_id': me,
        'sender_name': meName,
        'text': text,
        'at': ServerValue.timestamp,
        'rev': ServerValue.timestamp,
        'media_url': mediaUrl,
        'media_name': mediaName,
        'media_id': mediaId,
        if (mediaFileRoom.isNotEmpty) 'media_file_room': mediaFileRoom,
        'media_size': mediaSize,
        'thread_id': thread,
        'deleted': false,
      },
      'files/${room.id}/$mediaId': ?file,
    };
    if (thread.isNotEmpty) {
      final parent = 'messages/${room.id}/$thread';
      updates['$parent/reply_count'] = ServerValue.increment(1);
      updates['$parent/last_reply_at'] = ServerValue.timestamp;
      updates['$parent/rev'] = ServerValue.timestamp;
      if (!room.isChannel || room.isPrivate) {
        final preview = text.isNotEmpty ? text : mediaName;
        for (final entry in _summaryPaths(room).entries) {
          for (final field in entry.value.entries) {
            updates['${entry.key}/${field.key}'] = field.value;
          }
          updates['${entry.key}/thread_text'] = preview;
          updates['${entry.key}/thread_rev'] = ServerValue.timestamp;
          updates['${entry.key}/thread_sender'] = me;
          updates['${entry.key}/thread_sender_name'] = meName;
        }
      }
    } else {
      final preview = text.isNotEmpty ? text : mediaName;
      for (final entry in _summaryPaths(room).entries) {
        for (final field in entry.value.entries) {
          updates['${entry.key}/${field.key}'] = field.value;
        }
        updates['${entry.key}/last_text'] = preview;
        updates['${entry.key}/last_rev'] = ServerValue.timestamp;
        updates['${entry.key}/last_sender'] = me;
        updates['${entry.key}/last_sender_name'] = meName;
      }
    }
    await _root.update(updates);
    unawaited(
      _notifyChat(
        room: room,
        text: text,
        mediaName: mediaName,
        mediaUrl: mediaUrl,
        inThread: thread.isNotEmpty,
      ),
    );
  }

  /// Sends the new message to the other people in [room], on their phones
  /// and on their Windows or macOS apps.
  Future<void> _notifyChat({
    required ChatRoom room,
    required String text,
    required String mediaName,
    required String mediaUrl,
    required bool inThread,
  }) async {
    final bodyText = text.trim().isNotEmpty
        ? text.trim()
        : mediaName.trim().isNotEmpty
        ? mediaName.trim()
        : 'Sent a file';
    Iterable<String>? recipients;
    if (room.isPrivate) {
      final current = await _membersFor(room);
      recipients = current.keys;
    } else if (room.isChannel) {
      recipients = null;
    } else if (room.peerId.isNotEmpty) {
      recipients = [room.peerId];
    } else {
      return;
    }
    var title = room.title.trim();
    if (!room.isChannel) title = meName.trim().isEmpty ? me : meName.trim();
    if (title.isEmpty) title = 'The Alpha Agency';
    if (inThread) title = '$title · thread';
    final body = room.isChannel && meName.trim().isNotEmpty
        ? '${meName.trim()}: $bodyText'
        : bodyText;
    final imageName = mediaName.toLowerCase();
    final image =
        mediaUrl.startsWith('http') &&
            (imageName.endsWith('.png') ||
                imageName.endsWith('.jpg') ||
                imageName.endsWith('.jpeg') ||
                imageName.endsWith('.webp') ||
                imageName.endsWith('.gif'))
        ? mediaUrl
        : '';
    await NotificationSender.toPeople(
      employeeIds: recipients,
      title: title,
      message: body,
      type: 'chat',
      image: image,
      except: me,
      roomId: room.id,
    );
  }

  void _markRead(ChatRoom room) {
    if (room.latestRev <= (_marks[room.id] ?? 0)) return;
    _marks[room.id] = room.latestRev;
    _queueState();
  }

  Future<void> _cancelRoom() async {
    final subs = List.of(_roomSubs);
    _roomSubs.clear();
    for (final sub in subs) {
      await sub.cancel();
    }
    final roomId = openId;
    if (_saveLog?.isActive ?? false) {
      _saveLog!.cancel();
      if (roomId != null) await ChatStore.saveLog(me, roomId, log);
    }
  }

  void _queueLog(String roomId) {
    _saveLog?.cancel();
    final current = log;
    _saveLog = Timer(const Duration(milliseconds: 400), () {
      unawaited(ChatStore.saveLog(me, roomId, current));
    });
  }

  void _queueState() {
    _saveState?.cancel();
    _saveState = Timer(const Duration(milliseconds: 600), () {
      unawaited(
        ChatStore.saveState(
          me,
          rooms: [..._channels.values, ..._directs.values],
          marks: _marks,
        ),
      );
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final sub in [..._subs, ..._roomSubs]) {
      unawaited(sub.cancel());
    }
    final roomId = openId;
    if ((_saveLog?.isActive ?? false) && roomId != null) {
      unawaited(ChatStore.saveLog(me, roomId, log));
    }
    if (_saveState?.isActive ?? false) {
      unawaited(
        ChatStore.saveState(
          me,
          rooms: [..._channels.values, ..._directs.values],
          marks: _marks,
        ),
      );
    }
    _saveLog?.cancel();
    _saveState?.cancel();
    unawaited(_root.child('presence').child(me).remove().catchError((_) {}));
    super.dispose();
  }
}
