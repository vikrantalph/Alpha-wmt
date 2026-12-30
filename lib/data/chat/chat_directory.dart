import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

import '../../domain/models/chat.dart';
import '../notifications/chat_alerts.dart';
import '../notifications/local_alert.dart';
import '../notifications/studio_alerts.dart';
import 'chat_files.dart';
import 'chat_media.dart';
import 'chat_pager.dart';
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
/// * `hidden/{employee}/{room}/{messageId}` notes messages hidden for one person.
/// * `starred/{employee}/{room}/{messageId}` notes the My Notes copy of a star.
/// * `presence/{employee}` is present while that person is online.
///
/// Each person keeps three listeners: channels, their inbox, and presence.
/// An open room adds one more that asks only for changes after the cached
/// watermark, so cached messages are never read again.
class ChatDirectory extends ChangeNotifier {
  ChatDirectory({
    required String meId,
    required this.meName,
    this.readOnly = false,
  }) : me = chatKey(meId);

  final String me;
  final String meName;

  /// An admin looking at [me]'s chats. Nothing is written, cached, or
  /// announced, and [me] is not marked online.
  final bool readOnly;

  final Map<String, ChatRoom> _channels = {};

  /// Direct messages and private channels from this person's inbox.
  final Map<String, ChatRoom> _directs = {};
  final Map<String, int> _marks = {};
  final Map<String, int> _seenRev = {};
  final Set<String> online = {};

  /// Original room/message to the My Notes copy id.
  final Map<String, String> _stars = {};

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

  /// False until the room list matches the server. Catch-up after a Firebase
  /// notification must not post that same chat again.
  var _caughtUp = false;
  var _catching = false;

  FirebaseDatabase get _db => FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL: chatDatabaseUrl,
  );

  DatabaseReference get _root => _db.ref('chat');

  DatabaseReference _messages(String roomId) =>
      _root.child('messages').child(roomId);

  List<ChatRoom> get _allRooms => [..._channels.values, ..._directs.values];

  @protected
  void seedRooms(List<ChatRoom> rooms) {
    for (final room in rooms) {
      final stored = _namedNotes(room);
      (stored.kind == ChatKind.channel ? _channels : _directs)[stored.id] =
          stored;
    }
  }

  bool _inDates(ChatRoom room) => dates == null || _matched.contains(room.id);

  ChatRoom? roomById(String id) {
    final key = id.trim();
    if (key.isEmpty) return null;
    return _channels[key] ?? _directs[key];
  }

  List<ChatRoom> get channels => [
    for (final room in _allRooms)
      if (room.isChannel && _inDates(room)) room,
  ]..sort((a, b) => a.name.compareTo(b.name));

  /// The signed-in person's notes chat. It stays listed even before the
  /// first note is saved.
  ChatRoom get notesRoom {
    final id = notesRoomId(me);
    final existing = _directs[id];
    if (existing == null) {
      return ChatRoom(
        id: id,
        kind: ChatKind.direct,
        name: notesTitle,
        peerId: me,
      );
    }
    return _namedNotes(existing);
  }

  ChatRoom _namedNotes(ChatRoom room) {
    if (!isNotesRoomId(room.id) || room.name == notesTitle) return room;
    return ChatRoom(
      id: room.id,
      kind: room.kind,
      name: notesTitle,
      peerId: room.peerId.isEmpty ? me : room.peerId,
      topic: room.topic,
      lastText: room.lastText,
      lastRev: room.lastRev,
      lastSender: room.lastSender,
      lastSenderName: room.lastSenderName,
      threadText: room.threadText,
      threadRev: room.threadRev,
      threadSender: room.threadSender,
      threadSenderName: room.threadSenderName,
    );
  }

  List<ChatRoom> get directs {
    final list = [
      for (final room in _directs.values)
        if (!room.isPrivate && _inDates(room)) _namedNotes(room),
    ];
    final pending = opened;
    if (pending != null &&
        !pending.isChannel &&
        !_directs.containsKey(pending.id)) {
      list.add(_namedNotes(pending));
    }
    if (!readOnly &&
        dates == null &&
        !list.any((room) => room.id == notesRoom.id)) {
      list.add(notesRoom);
    }
    list.sort((a, b) => b.latestRev.compareTo(a.latestRev));
    final notesAt = list.indexWhere((room) => isNotesRoomId(room.id));
    if (notesAt > 0) list.insert(0, list.removeAt(notesAt));
    return list;
  }

  bool isUnread(ChatRoom room) {
    if (readOnly) return false;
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
    if (readOnly) return false;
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
    if (readOnly) return _startViewing();
    _hiddenForMe.addAll(await ChatStore.loadHidden(me));
    final state = await ChatStore.loadState(me);
    for (final room in state.rooms) {
      final stored = _namedNotes(room);
      (stored.kind == ChatKind.channel ? _channels : _directs)[stored.id] =
          stored;
      _seenRev[stored.id] = stored.latestRev;
    }
    _marks.addAll(state.marks);
    ready = true;
    _notify();

    _catching = true;
    try {
      await _syncSeen();
    } finally {
      _catching = false;
    }
    if (_disposed) return;
    _listenLive();
    if (_caughtUp) {
      StudioAlerts.chatReady = true;
    } else {
      unawaited(_resumeLive());
    }
    unawaited(_ensureGeneral());
    unawaited(_shareHidden(_hiddenForMe));
  }

  void _listenLive() {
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
    if (!readOnly) {
      final stars = _root.child('starred').child(me);
      _subs.add(stars.onValue.listen(_onStars, onError: _readError));
    }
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
  }

  /// Reads the current rooms and remembers their latest rev without alerting.
  Future<void> _syncSeen() async {
    try {
      final channels = await _root.child('channels').get();
      if (_disposed) return;
      _remember(_channels, channels, ChatRoom.fromChannel);
      final inbox = await _root.child('inbox').child(me).get();
      if (_disposed) return;
      _remember(_directs, inbox, ChatRoom.fromInbox, inbox: true);
      _caughtUp = true;
    } on Object catch (error, stack) {
      debugPrint('Chat catch-up failed: $error\n$stack');
    }
  }

  void _remember(
    Map<String, ChatRoom> rooms,
    DataSnapshot snapshot,
    ChatRoom? Function(String id, Object? value) read, {
    bool inbox = false,
  }) {
    for (final child in snapshot.children) {
      final room = read(child.key ?? '', child.value);
      if (room == null) continue;
      final stored = inbox ? _namedNotes(room) : room;
      rooms[stored.id] = stored;
      _seenRev[stored.id] = stored.latestRev;
    }
    _notify();
  }

  Future<void> _resumeLive() async {
    if (_disposed || readOnly || _catching) return;
    _catching = true;
    _caughtUp = false;
    StudioAlerts.chatReady = false;
    try {
      await _syncSeen();
      if (!_caughtUp && !_disposed) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!_disposed) await _syncSeen();
      }
    } finally {
      _catching = false;
      if (!_disposed && _caughtUp) StudioAlerts.chatReady = true;
    }
  }

  void _startViewing() {
    void failed(Object failure, StackTrace stack) {
      _readError(failure, stack);
      ready = true;
      error = 'Chats could not be loaded.';
      _notify();
    }

    _subs
      ..add(
        _root.child('channels').onValue.listen((event) {
          _fill(_channels, event.snapshot, ChatRoom.fromChannel);
        }, onError: failed),
      )
      ..add(
        _root.child('inbox').child(me).onValue.listen((event) {
          ready = true;
          _fill(_directs, event.snapshot, ChatRoom.fromInbox);
        }, onError: failed),
      )
      ..add(
        _root.child('presence').onValue.listen((event) {
          online
            ..clear()
            ..addAll([for (final child in event.snapshot.children) ?child.key]);
          _notify();
        }, onError: _readError),
      );
  }

  void _fill(
    Map<String, ChatRoom> rooms,
    DataSnapshot snapshot,
    ChatRoom? Function(String id, Object? value) read,
  ) {
    final current = openId;
    final had = current != null && rooms.containsKey(current);
    rooms.clear();
    for (final child in snapshot.children) {
      final room = read(child.key ?? '', child.value);
      if (room != null) rooms[room.id] = room;
    }
    if (had) {
      final room = rooms[current];
      if (room == null) {
        closeRoom();
      } else {
        opened = room;
      }
    }
    _notify();
    final range = dates;
    if (range == null) return;
    for (final room in rooms.values) {
      if (range.holds(room.lastRev)) _checked.remove(room.id);
    }
    unawaited(_matchRooms());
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
    final named = _namedNotes(room);
    _directs[named.id] = named;
    _arrived(named, changed: event.type == DatabaseEventType.childChanged);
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
    final known = _seenRev.containsKey(room.id);
    final seen = _seenRev[room.id] ?? 0;
    final freshMessage = room.lastRev > seen;
    final freshReply = room.threadRev > seen && room.threadRev > room.lastRev;
    _seenRev[room.id] = room.latestRev;
    // After a relaunch the first server snapshot is childAdded. Catch-up of a
    // message Firebase already showed is not a new local alert.
    final alert = changed || (known && room.latestRev > seen);
    if (room.id == openId) {
      opened = room;
      if (foreground) _marks[room.id] = room.latestRev;
    }
    final quiet = room.id == openId && foreground;
    // A running Mac still posts the chat alert. The system push can arrive
    // late, or the local notifications plugin can swallow the remote banner
    // while the app is open.
    if (announceLiveAlert(caughtUp: _caughtUp) && alert && !quiet) {
      if (freshReply && chatKey(room.threadSender) != me) {
        final body = room.threadText.trim();
        if (body.isNotEmpty) {
          final who = room.threadSenderName.trim();
          unawaited(
            ChatAlerts.show(
              title: '${room.title} · thread',
              body: room.isChannel && who.isNotEmpty ? '$who: $body' : body,
              roomId: room.id,
            ),
          );
        }
      } else if (freshMessage && chatKey(room.lastSender) != me) {
        final body = room.lastText.trim();
        if (body.isNotEmpty) {
          final who = room.lastSenderName.trim();
          unawaited(
            ChatAlerts.show(
              title: room.title,
              body: room.isChannel && who.isNotEmpty ? '$who: $body' : body,
              roomId: room.id,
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
    if (value) unawaited(_resumeLive());
    _notify();
  }

  Future<void> openRoom(ChatRoom room) async {
    if (openId == room.id) return;
    final closes = _closes;
    await _cancelRoom();
    if (readOnly && _disposed) return;
    if (closes != _closes) return;
    pager = null;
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

    if (readOnly) return _openPaged(room.id);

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

  /// Reloads the room list and the open conversation from the server.
  Future<void> refresh() async {
    if (_disposed) return;
    try {
      final channels = await _root.child('channels').get();
      if (_disposed) return;
      _fill(_channels, channels, ChatRoom.fromChannel);
      final inbox = await _root.child('inbox').child(me).get();
      if (_disposed) return;
      _fill(_directs, inbox, ChatRoom.fromInbox);
      final roomId = openId;
      if (roomId == null) return;
      if (readOnly) {
        await loadPages(roomId);
        return;
      }
      final snap = await _messages(roomId)
          .orderByKey()
          .limitToLast(_page)
          .get();
      if (openId != roomId) return;
      for (final child in snap.children) {
        final message = ChatMessage.fromDatabase(
          child.key ?? '',
          child.value,
          roomId: roomId,
        );
        if (message == null) continue;
        log.upsert(message);
      }
      _queueLog(roomId);
      _notify();
    } on Object catch (error, stack) {
      debugPrint('Chat was not refreshed: $error\n$stack');
    }
  }

  /// Pages of the open room in a view-only desk.
  ChatPager? pager;
  bool loadingPage = false;

  /// Limits viewed messages to these days. Stays on across rooms.
  ChatDates? dates;

  Future<void> _openPaged(String roomId) {
    _hiddenForMe.clear();
    _roomSubs.add(
      _root.child('hidden/$me/$roomId').onValue.listen((event) {
        if (openId != roomId) return;
        _hiddenForMe
          ..clear()
          ..addAll([
            for (final child in event.snapshot.children)
              if (child.key != null) '$roomId/${child.key}',
          ]);
        _notify();
      }, onError: _readError),
    );
    return loadPages(roomId);
  }

  /// Reads rows for the view-only pages.
  @protected
  Future<List<ChatRow>> fetchRows(
    String roomId, {
    String? from,
    String? before,
    required int limit,
  }) async {
    Query query = _messages(roomId).orderByKey();
    if (from != null) query = query.startAt(from);
    if (before != null) query = query.endBefore(before);
    final snap = await query.limitToLast(limit).get();
    return [
      for (final child in snap.children)
        (
          key: child.key ?? '',
          message: ChatMessage.fromDatabase(
            child.key ?? '',
            child.value,
            roomId: roomId,
          ),
        ),
    ];
  }

  @protected
  Future<void> loadPages(String roomId) {
    final next = ChatPager(
      ({from, before, required limit}) =>
          fetchRows(roomId, from: from, before: before, limit: limit),
      dates: dates,
      size: _page,
    );
    pager = next;
    log = MessageLog();
    threadId = null;
    loadingPage = false;
    return _turnPage(next.first);
  }

  Future<void> _turnPage(Future<void> Function() turn) async {
    final current = pager;
    if (current == null || loadingPage) return;
    loadingPage = true;
    error = null;
    _notify();
    try {
      await turn();
      if (pager != current) return;
      _showPage(current);
    } on Object catch (failure, stack) {
      debugPrint('Messages were not read: $failure\n$stack');
      if (pager == current) error = 'Messages could not be loaded.';
    } finally {
      if (pager == current) {
        loadingPage = false;
        _notify();
      }
    }
  }

  void _showPage(ChatPager current) {
    threadId = null;
    log = MessageLog();
    for (final message in current.page) {
      log.upsert(message);
    }
  }

  Future<void> olderPage() async {
    final current = pager;
    if (current != null) await _turnPage(current.older);
  }

  Future<void> retryPage() async {
    final current = pager;
    if (current != null) await _turnPage(current.first);
  }

  void newerPage() {
    final current = pager;
    if (current == null || loadingPage) return;
    current.newer();
    error = null;
    _showPage(current);
    _notify();
  }

  /// Rooms with messages inside [dates], and rooms already checked.
  final Set<String> _matched = {};
  final Set<String> _checked = {};
  int _searching = 0;
  bool searchFailed = false;

  bool get searchingDates => _searching > 0;

  Future<void> filterDates(ChatDates? value) async {
    dates = value;
    _matched.clear();
    _checked.clear();
    _searching = 0;
    searchFailed = false;
    final roomId = openId;
    final search = _matchRooms();
    if (roomId != null) await loadPages(roomId);
    await search;
  }

  Future<void> _matchRooms() async {
    final range = dates;
    if (range == null) return _notify();
    final todo = [
      for (final room in _allRooms)
        if (_checked.add(room.id)) room,
    ];
    if (todo.isEmpty) return _notify();
    _searching++;
    _notify();
    var next = 0;
    Future<void> work() async {
      while (next < todo.length && dates == range && !_disposed) {
        final room = todo[next++];
        try {
          final found = await _hasMessages(room, range);
          if (dates != range) return;
          if (found) {
            _matched.add(room.id);
            _notify();
          } else if (openId == room.id) {
            error = null;
            closeRoom();
          }
        } on Object catch (failure, stack) {
          _readError(failure, stack);
          if (dates != range) return;
          _checked.remove(room.id);
          searchFailed = true;
        }
      }
    }

    await Future.wait([for (var i = 0; i < 6; i++) work()]);
    if (dates != range) return;
    _searching--;
    _notify();
  }

  Future<bool> _hasMessages(ChatRoom room, ChatDates range) async {
    if (room.lastRev > 0 && range.holds(room.lastRev)) return true;
    if (room.lastRev > 0 && room.lastRev < range.start) return false;
    final probe = ChatPager(
      ({from, before, required limit}) =>
          fetchRows(room.id, from: from, before: before, limit: limit),
      dates: range,
      size: 1,
    );
    await probe.first();
    return probe.page.isNotEmpty;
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

  int _closes = 0;

  void closeRoom() {
    _closes++;
    unawaited(_cancelRoom());
    pager = null;
    loadingPage = false;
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
    if (readOnly || peer.isEmpty) return;
    if (peer == me) {
      await openRoom(_directs[notesRoomId(me)] ?? notesRoom);
      return;
    }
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
    if (readOnly) return 'This chat is view only.';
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

  String _starKey(ChatMessage message) => '${message.roomId}/${message.id}';

  bool isStarred(ChatMessage message) =>
      !message.starred && _stars.containsKey(_starKey(message));

  void _onStars(DatabaseEvent event) {
    _stars.clear();
    final value = event.snapshot.value;
    if (value is Map) {
      for (final room in value.entries) {
        final messages = room.value;
        if (messages is! Map) continue;
        for (final message in messages.entries) {
          final noteId = message.value?.toString() ?? '';
          if (noteId.isEmpty) continue;
          _stars['${room.key}/${message.key}'] = noteId;
        }
      }
    }
    _notify();
  }

  /// Marks a note in My Notes done, or clears that mark.
  Future<void> toggleCheck(ChatMessage message) async {
    if (readOnly ||
        message.removed ||
        message.system ||
        message.starred ||
        !isNotesRoomId(message.roomId)) {
      return;
    }
    final next = !message.checked;
    final path = 'messages/${message.roomId}/${message.id}';
    await _guard('The note was not checked.', () async {
      await _root.update({
        '$path/checked': next,
        '$path/rev': ServerValue.timestamp,
      });
      log.upsert(
        ChatMessage(
          id: message.id,
          roomId: message.roomId,
          senderId: message.senderId,
          senderName: message.senderName,
          text: message.text,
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
          deletedBy: message.deletedBy,
          deletedByName: message.deletedByName,
          edited: message.edited,
          mediaId: message.mediaId,
          mediaFileRoom: message.mediaFileRoom,
          mediaSize: message.mediaSize,
          system: message.system,
          checked: next,
        ),
      );
      _queueLog(message.roomId);
    }, block: false);
  }

  /// Removes a starred copy from My Notes and clears the star on the original.
  Future<void> unstarNote(ChatMessage message) async {
    if (readOnly || !message.starred || message.removed) return;
    final room = message.starRoom.trim();
    final original = message.starMessage.trim();
    await _guard('The star was not removed.', () async {
      await _root.update({
        'messages/${message.roomId}/${message.id}/deleted': true,
        'messages/${message.roomId}/${message.id}/rev': ServerValue.timestamp,
        if (room.isNotEmpty && original.isNotEmpty)
          'starred/$me/$room/$original': null,
      });
      if (room.isNotEmpty && original.isNotEmpty) {
        _stars.remove('$room/$original');
      }
      log.upsert(
        ChatMessage(
          id: message.id,
          roomId: message.roomId,
          senderId: message.senderId,
          senderName: message.senderName,
          text: message.text,
          at: message.at,
          rev: message.rev + 1,
          mediaUrl: message.mediaUrl,
          mediaName: message.mediaName,
          threadId: message.threadId,
          replyCount: message.replyCount,
          lastReplyAt: message.lastReplyAt,
          reactions: message.reactions,
          deleted: true,
          hiddenForEveryone: message.hiddenForEveryone,
          deletedBy: message.deletedBy,
          deletedByName: message.deletedByName,
          edited: message.edited,
          mediaId: message.mediaId,
          mediaFileRoom: message.mediaFileRoom,
          mediaSize: message.mediaSize,
          system: message.system,
          starred: true,
          starFromName: message.starFromName,
          starAt: message.starAt,
          starRoom: message.starRoom,
          starMessage: message.starMessage,
        ),
      );
      _queueLog(message.roomId);
      _notify();
    }, block: false);
  }

  /// Saves [message] into My Notes, or removes that saved copy.
  Future<void> toggleStar(ChatMessage message) async {
    if (readOnly || message.removed || message.system || message.starred) {
      return;
    }
    if (message.text.trim().isEmpty && !message.hasMedia) return;
    final key = _starKey(message);
    final existing = _stars[key];
    await _guard(
      existing == null
          ? 'The message was not starred.'
          : 'The star was not removed.',
      () async {
        if (existing != null) {
          await _root.update({
            'messages/${notesRoom.id}/$existing/deleted': true,
            'messages/${notesRoom.id}/$existing/rev': ServerValue.timestamp,
            'starred/$me/${message.roomId}/${message.id}': null,
          });
          _stars.remove(key);
          _notify();
          return;
        }
        final notes = notesRoom;
        final id = _messages(notes.id).push().key!;
        final body = message.text.trim().isNotEmpty
            ? message.text
            : message.mediaName;
        final from = message.senderName.trim().isEmpty
            ? message.senderId
            : message.senderName.trim();
        final when = message.at > 0
            ? message.at
            : DateTime.now().millisecondsSinceEpoch;
        await _root.update({
          'inbox/$me/${notes.id}/peer_id': me,
          'inbox/$me/${notes.id}/peer_name': notesTitle,
          'messages/${notes.id}/$id': {
            'sender_id': me,
            'sender_name': meName,
            'text': body,
            'at': when,
            'rev': ServerValue.timestamp,
            'starred': true,
            'star_from_name': from,
            'star_at': when,
            'star_room': message.roomId,
            'star_message': message.id,
            'deleted': false,
          },
          'starred/$me/${message.roomId}/${message.id}': id,
          'inbox/$me/${notes.id}/last_text': body,
          'inbox/$me/${notes.id}/last_rev': ServerValue.timestamp,
          'inbox/$me/${notes.id}/last_sender': me,
          'inbox/$me/${notes.id}/last_sender_name': meName,
        });
        _stars[key] = id;
        _directs[notes.id] = notes;
        _notify();
      },
      block: false,
    );
  }

  /// Copies [message] text and/or file into [target] as a new message from me.
  Future<void> forward(ChatMessage message, ChatRoom target) async {
    if (message.removed || message.system) return;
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
    if (readOnly) return;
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
    if (message.senderId != me || message.removed || text.isEmpty) return;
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
          mediaFileRoom: message.mediaFileRoom,
          mediaSize: message.mediaSize,
          system: message.system,
          checked: message.checked,
        ),
      );
      _queueLog(message.roomId);
    }, block: false);
  }

  Future<void> react(ChatMessage message, String emoji) async {
    if (message.removed) return;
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
  /// Viewers still see them.
  bool isHidden(ChatMessage message) => !readOnly && _wasDeleted(message);

  /// True when a viewer is looking at a message its owner cannot see.
  bool showsDeleted(ChatMessage message) => readOnly && _wasDeleted(message);

  bool _wasDeleted(ChatMessage message) =>
      message.deleted ||
      message.hiddenForEveryone ||
      _hiddenForMe.contains(_hiddenKey(message));

  /// Only the sender can delete a message for everyone.
  bool canDeleteForEveryone(ChatMessage message) =>
      !readOnly &&
      message.senderId == me &&
      !message.system &&
      !message.removed;

  /// What others read in place of a message deleted for everyone.
  String? deletedNote(ChatMessage message) {
    if (readOnly || !message.removed) return null;
    final who = message.deletedByName.isNotEmpty
        ? message.deletedByName
        : message.deletedBy;
    return who.isEmpty
        ? 'This message was deleted'
        : 'This message was deleted by $who';
  }

  /// Messages drawn in the conversation. Others see a placeholder for a
  /// message deleted for everyone, and the person who deleted it sees nothing.
  bool isShown(ChatMessage message) {
    if (readOnly) return true;
    if (_hiddenForMe.contains(_hiddenKey(message))) return false;
    if (!message.removed) return true;
    final by = message.deletedBy.isEmpty ? message.senderId : message.deletedBy;
    return by != me;
  }

  List<ChatMessage> get shownTop => [
    for (final message in log.top)
      if (isShown(message)) message,
  ];

  List<ChatMessage> shownThread(String parentId) => [
    for (final message in log.thread(parentId))
      if (isShown(message)) message,
  ];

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
    if (readOnly) return;
    _hiddenForMe.add(_hiddenKey(message));
    _notify();
    unawaited(_shareHidden([_hiddenKey(message)]));
    await ChatStore.saveHidden(me, _hiddenForMe);
  }

  /// Notes locally hidden messages on the server so admins can see them
  /// marked as deleted.
  Future<void> _shareHidden(Iterable<String> keys) async {
    final updates = <String, Object?>{
      for (final key in keys)
        if (RegExp(r'^[^.$#\[\]/]+/[^.$#\[\]/]+$').hasMatch(key))
          'hidden/$me/$key': true,
    };
    if (updates.isEmpty) return;
    try {
      await _root.update(updates);
    } on Object catch (error, stack) {
      debugPrint('Hidden messages were not noted: $error\n$stack');
    }
  }

  /// Hides [message] for everyone by marking it. The message and its file
  /// stay on the server.
  Future<void> deleteForEveryone(ChatMessage message) async {
    if (!canDeleteForEveryone(message)) return;
    final path = 'messages/${message.roomId}/${message.id}';
    await _guard('The message was not hidden.', () async {
      await _root.update({
        '$path/hidden_for_everyone': true,
        '$path/deleted_by': me,
        '$path/deleted_by_name': meName,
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
    if (readOnly) return;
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
    if (isNotesRoomId(room.id) || chatKey(room.peerId) == me) {
      return {
        'inbox/$me/${room.id}': {'peer_id': me, 'peer_name': notesTitle},
      };
    }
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
    if (readOnly) return;
    _saveLog?.cancel();
    final current = log;
    _saveLog = Timer(const Duration(milliseconds: 400), () {
      unawaited(ChatStore.saveLog(me, roomId, current));
    });
  }

  void _queueState() {
    if (readOnly) return;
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
    if (!readOnly) StudioAlerts.chatReady = false;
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
    if (!readOnly) {
      unawaited(_root.child('presence').child(me).remove().catchError((_) {}));
    }
    super.dispose();
  }
}
