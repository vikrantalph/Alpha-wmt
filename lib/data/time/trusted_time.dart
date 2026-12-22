import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:ntp/ntp.dart';

import '../api/studio_api.dart';

/// Current time from a network time source, expressed in India Standard Time.
/// The device clock and the device time zone are not used.
abstract final class TrustedTime {
  static const unavailableMessage =
      'Could not verify the current time. Check your internet connection and try again.';

  static const _indiaOffset = Duration(hours: 5, minutes: 30);

  static DateTime _india(DateTime value) {
    final india = value.toUtc().add(_indiaOffset);
    return DateTime(
      india.year,
      india.month,
      india.day,
      india.hour,
      india.minute,
      india.second,
      india.millisecond,
    );
  }

  static Future<DateTime?> _ntp() async {
    try {
      final value = await NTP.now(timeout: const Duration(seconds: 5));
      return _india(value);
    } on Object catch (error) {
      debugPrint('Network time was not read: $error');
      return null;
    }
  }

  static Future<DateTime?> _serverDate() async {
    try {
      final response = await http
          .head(Uri.parse(StudioApi.baseUrl))
          .timeout(const Duration(seconds: 8));
      final header = response.headers['date'];
      if (header == null || header.trim().isEmpty) return null;
      return _india(HttpDate.parse(header));
    } on Object catch (error) {
      debugPrint('Server time was not read: $error');
      return null;
    }
  }

  /// Returns the trusted time, or null when no network time source responds.
  static Future<DateTime?> now() async {
    return await _ntp() ?? await _serverDate();
  }
}
