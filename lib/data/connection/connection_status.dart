import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

import '../chat/chat_directory.dart';

/// Tracks whether the app can reach the server, using the Realtime Database
/// connection state. Firebase reconnects on its own when the network returns.
class ConnectionStatus extends ChangeNotifier {
  ConnectionStatus._();

  static final ConnectionStatus instance = ConnectionStatus._();

  StreamSubscription<DatabaseEvent>? _subscription;
  Timer? _offlineDelay;
  Timer? _restoredDelay;
  bool _online = true;
  bool _restored = false;
  bool _started = false;
  bool _seenConnection = false;

  bool get online => _online;

  /// True for a short time after the connection comes back.
  bool get restored => _restored;

  void start() {
    if (_started) return;
    _started = true;
    try {
      _subscription =
          FirebaseDatabase.instanceFor(
                app: Firebase.app(),
                databaseURL: chatDatabaseUrl,
              )
              .ref('.info/connected')
              .onValue
              .listen(
                (event) => _update(event.snapshot.value == true),
                onError: (Object error) {
                  debugPrint('Connection state was not read: $error');
                },
              );
    } on Object catch (error) {
      debugPrint('Connection state was not watched: $error');
      _started = false;
    }
  }

  void _update(bool connected) {
    if (connected) {
      _seenConnection = true;
      _offlineDelay?.cancel();
      _offlineDelay = null;
      if (_online) return;
      _online = true;
      _restored = true;
      notifyListeners();
      _restoredDelay?.cancel();
      _restoredDelay = Timer(const Duration(seconds: 3), () {
        _restored = false;
        notifyListeners();
      });
      return;
    }

    if (_offlineDelay != null || !_online) return;
    // The connection is briefly down while the app starts, so wait before
    // telling the user that there is no connection.
    _offlineDelay = Timer(Duration(seconds: _seenConnection ? 2 : 5), () {
      _offlineDelay = null;
      if (_online) {
        _online = false;
        _restored = false;
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _offlineDelay?.cancel();
    _restoredDelay?.cancel();
    super.dispose();
  }
}
