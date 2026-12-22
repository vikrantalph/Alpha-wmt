import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../../app_const.dart';

enum LocationPrompt { device, app }

class LocationGate {
  const LocationGate({
    this.message,
    this.mocked = false,
    this.prompt,
    this.meters,
  });

  final String? message;
  final bool mocked;
  final LocationPrompt? prompt;
  final double? meters;

  bool get allowed => message == null;
}

class StudioLocation {
  static const targetLat = 28.414617;
  static const targetLng = 77.0655586;

  /// Asks for location access without reading a fix.
  static Future<LocationGate> prepare() async {
    try {
      return await _access() ?? const LocationGate();
    } on LocationServiceDisabledException {
      return const LocationGate(
        message: 'Allow location first.',
        prompt: LocationPrompt.device,
      );
    } on Object {
      return const LocationGate(message: 'Could not read your location.');
    }
  }

  /// Reads a new fix on every call. [LocationGate.allowed] when that fix is real
  /// and inside [allowedMeters], or the Firebase `area_coverage` on [AppConst].
  static Future<LocationGate> check({double? allowedMeters}) async {
    final limit = allowedMeters ?? AppConst.allowedMeters;
    try {
      final blocked = await _access();
      if (blocked != null) return blocked;
      final position = await Geolocator.getCurrentPosition(
        locationSettings: _freshFix(),
      );
      if (position.isMocked) {
        return const LocationGate(
          mocked: true,
          message: 'Mock location detected. Blocked for 10 days or please contact to HR department.',
        );
      }
      final meters = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        targetLat,
        targetLng,
      );
      if (meters > limit) {
        return LocationGate(
          meters: meters,
          message:
              'You are not at the allowed punch in location. ${_away(meters, limit)} m away.',
        );
      }
      return LocationGate(meters: meters);
    } on TimeoutException {
      return const LocationGate(message: 'Could not read your location.');
    } on LocationServiceDisabledException {
      return const LocationGate(
        message: 'Allow location first.',
        prompt: LocationPrompt.device,
      );
    } on Object {
      return const LocationGate(message: 'Could not read your location.');
    }
  }

  static Future<LocationGate?> _access() async {
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) {
      return const LocationGate(
        message: 'Allow location first.',
        prompt: LocationPrompt.device,
      );
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return const LocationGate(
        message: 'Allow location first.',
        prompt: LocationPrompt.app,
      );
    }
    return null;
  }

  static LocationSettings _freshFix() {
    const limit = Duration(seconds: 20);
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.best,
        maxUpdateAge: Duration.zero,
        timeLimit: limit,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.best,
        allowBackgroundLocationUpdates: false,
        timeLimit: limit,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.best,
      timeLimit: limit,
    );
  }

  static int _away(double meters, double allowed) {
    final shown = meters.round();
    if (shown <= allowed.round()) return meters.ceil();
    return shown;
  }
}
