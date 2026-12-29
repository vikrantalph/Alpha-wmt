import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app.dart';
import 'data/api/trusted_roots.dart';
import 'data/chat/chat_directory.dart';
import 'data/notifications/agency_push.dart';
import 'firebase_desktop.dart';

export 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  TrustedRoots.install();
  try {
    await Firebase.initializeApp(options: windowsFirebaseOptions());
    // Keep previously loaded data on the device so it can be shown offline.
    try {
      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: true,
        cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
      );
    } on Object catch (error) {
      debugPrint('Firestore local storage was not enabled: $error');
    }
    try {
      FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: chatDatabaseUrl,
      ).setPersistenceEnabled(true);
    } on Object catch (error) {
      debugPrint('Database local storage was not enabled: $error');
    }
  } on Object catch (error, stack) {
    debugPrint('Firebase was not started: $error\n$stack');
  }
  if (defaultTargetPlatform != TargetPlatform.windows) {
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  }
  prepareSystemChrome();
  runApp(const AlphaWorkforceApp());
  if (defaultTargetPlatform != TargetPlatform.windows) {
    try {
      await AgencyPush.start().timeout(const Duration(seconds: 8));
    } on Object catch (error, stack) {
      debugPrint('Push was not started: $error\n$stack');
    }
  }
}
