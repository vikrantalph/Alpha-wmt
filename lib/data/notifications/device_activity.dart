import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../domain/models/chat.dart';
import '../chat/chat_directory.dart';

/// Records which of this person's devices currently has the app open,
/// and which chat conversation is on screen.
///
/// Stored under `chat/active_devices/{employee}/{session}` so a phone and a
/// Mac can be open at the same time without overwriting each other.
class DeviceActivity {
  static final String _session =
      '${DateTime.now().microsecondsSinceEpoch}_${identityHashCode(Object())}';

  static DatabaseReference? _ref;
  static StreamSubscription<DatabaseEvent>? _connection;
  static Timer? _heartbeat;
  static String _employee = '';
  static bool _open = true;
  static String _room = '';
  static bool _chatVisible = false;

  static bool get _software =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows;

  static DatabaseReference get _root => FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL: chatDatabaseUrl,
  ).ref('chat/active_devices');

  static Future<void> start(String employeeId) async {
    final id = chatKey(employeeId);
    if (id.isEmpty) return;
    if (_employee == id && _ref != null) {
      await _write();
      return;
    }
    await stop();
    _employee = id;
    _ref = _root.child(id).child(_session);
    _open = _isOpen(WidgetsBinding.instance.lifecycleState);
    try {
      _connection =
          FirebaseDatabase.instanceFor(
            app: Firebase.app(),
            databaseURL: chatDatabaseUrl,
          ).ref('.info/connected').onValue.listen((event) async {
            if (event.snapshot.value != true) return;
            final ref = _ref;
            if (ref == null) return;
            try {
              await ref.onDisconnect().remove();
              await _write();
            } on Object catch (error) {
              debugPrint('Open device was not recorded: $error');
            }
          });
    } on Object catch (error) {
      debugPrint('Open device was not recorded: $error');
    }
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_write()),
    );
  }

  static bool _isOpen(AppLifecycleState? state) {
    return state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
  }

  static void setLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      unawaited(stop());
      return;
    }
    final open = _isOpen(state);
    if (open == _open) return;
    _open = open;
    unawaited(_write());
  }

  /// [roomId] is the conversation on screen. Pass an empty value when the
  /// chat page is not showing.
  static void setOpenChat(String? roomId, {required bool visible}) {
    final room = visible ? (roomId ?? '') : '';
    if (room == _room && visible == _chatVisible) return;
    _room = room;
    _chatVisible = visible;
    unawaited(_write());
  }

  static Future<void> _write() async {
    final ref = _ref;
    if (ref == null) return;
    try {
      await ref.set({
        'platform': _software ? 'software' : 'phone',
        'open': _open,
        'open_room': _chatVisible && _open ? _room : '',
        'chat_visible': _chatVisible && _open,
        'at': ServerValue.timestamp,
      });
    } on Object catch (error) {
      debugPrint('Open device was not recorded: $error');
    }
  }

  static Future<void> stop() async {
    _heartbeat?.cancel();
    _heartbeat = null;
    await _connection?.cancel();
    _connection = null;
    final ref = _ref;
    _ref = null;
    _employee = '';
    _room = '';
    _chatVisible = false;
    if (ref == null) return;
    try {
      await ref.onDisconnect().cancel();
      await ref.remove();
    } on Object catch (error) {
      debugPrint('Open device was not cleared: $error');
    }
  }
}
