import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Windows has no native Firebase file. It uses the Android app in the same
/// Firebase project. macOS reads GoogleService-Info.plist instead.
FirebaseOptions? windowsFirebaseOptions() {
  if (defaultTargetPlatform != TargetPlatform.windows) return null;
  return const FirebaseOptions(
    apiKey: 'AIzaSyALafxt40WZbP4zAlXYr6Ohsfg9Q7Zm7n8',
    appId: '1:707531818441:android:037f9fd87ea432a2d45418',
    messagingSenderId: '707531818441',
    projectId: 'thealphaagency-1e87c',
    storageBucket: 'thealphaagency-1e87c.firebasestorage.app',
  );
}
