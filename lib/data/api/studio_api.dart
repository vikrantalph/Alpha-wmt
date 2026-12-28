import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class StaffAccount {
  const StaffAccount({
    required this.employeeId,
    required this.token,
    required this.username,
    required this.firstName,
    required this.lastName,
    required this.email,
    required this.mobile,
    required this.punchedIn,
    required this.attendanceVisible,
    required this.superuser,
    this.areaCoverage,
  });

  final String employeeId;
  final String token;
  final String username;
  final String firstName;
  final String lastName;
  final String email;
  final String mobile;
  final bool punchedIn;
  final bool attendanceVisible;
  final bool superuser;
  final double? areaCoverage;

  String get name {
    final joined = '$firstName $lastName'.trim();
    return joined.isEmpty ? username : joined;
  }

  StaffAccount copyWith({bool? punchedIn}) {
    return StaffAccount(
      employeeId: employeeId,
      token: token,
      username: username,
      firstName: firstName,
      lastName: lastName,
      email: email,
      mobile: mobile,
      punchedIn: punchedIn ?? this.punchedIn,
      attendanceVisible: attendanceVisible,
      superuser: superuser,
      areaCoverage: areaCoverage,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'employee_id': employeeId,
      'token': token,
      'username': username,
      'first_name': firstName,
      'last_name': lastName,
      'email': email,
      'mobile': mobile,
      'is_punch_in': punchedIn ? 'IN' : 'OUT',
      'is_attendance_visible': attendanceVisible,
      'is_superuser': superuser,
      if (areaCoverage != null) 'area_coverage': areaCoverage,
    };
  }

  factory StaffAccount.fromJson(Map json) {
    final employeeId = json['employee_id']?.toString() ?? '';
    return StaffAccount(
      employeeId: employeeId,
      token: json['token']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      firstName: json['first_name']?.toString() ?? '',
      lastName: json['last_name']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      mobile: json['mobile']?.toString() ?? '',
      punchedIn: json['is_punch_in']?.toString().toUpperCase() == 'IN',
      attendanceVisible: json['is_attendance_visible'] == true,
      superuser: json['is_superuser'] == true,
      areaCoverage: areaCoverageOf(json['area_coverage']),
    );
  }
}

double? areaCoverageOf(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString());
}

class LoginOutcome {
  const LoginOutcome._({required this.message, this.account});

  const LoginOutcome.fail(String message) : this._(message: message);

  final String message;
  final StaffAccount? account;

  bool get accepted => account != null;
}

class StudioApi {
  static const baseUrl = 'https://projects.thealphagency.com/apis/v1/';
  static const timeout = Duration(seconds: 30);

  Future<LoginOutcome> loginById(String employeeId) async {
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('${baseUrl}login_by_id'),
    );
    request.fields['employee_id'] = employeeId;
    final streamed = await request.send().timeout(timeout);
    final body = await streamed.stream.bytesToString().timeout(timeout);
    final decoded = jsonDecode(body);
    if (decoded is! Map) {
      return const LoginOutcome.fail('Could not read the studio response.');
    }
    final message = decoded['message']?.toString() ?? 'Could not sign in.';
    final failed = decoded['error'] == true || streamed.statusCode >= 400;
    final data = decoded['data'];
    if (failed || data is! Map) return LoginOutcome.fail(message);
    return LoginOutcome._(
      message: message,
      account: StaffAccount(
        employeeId: employeeId,
        token: data['token']?.toString() ?? '',
        username: data['username']?.toString() ?? '',
        firstName: data['first_name']?.toString() ?? '',
        lastName: data['last_name']?.toString() ?? '',
        email: data['email']?.toString() ?? '',
        mobile: data['mobile']?.toString() ?? '',
        punchedIn: data['is_punch_in']?.toString().toUpperCase() == 'IN',
        attendanceVisible: data['is_attendance_visible'] == true,
        superuser: data['is_superuser'] == true,
        areaCoverage: areaCoverageOf(data['area_coverage']),
      ),
    );
  }

  /// Records a punch that already passed the studio geofence.
  /// Returns the server message when the punch was not saved.
  Future<String?> punchInOut({
    required String token,
    required String employeeId,
    required String type,
    required double distance,
  }) async {
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('${baseUrl}punch_in_out'),
    );
    request.headers['Authorization'] = 'token $token';
    request.fields['token'] = token;
    request.fields['employee_id'] = employeeId;
    request.fields['type'] = type;
    request.fields['distance'] = distance.toStringAsFixed(1);
    request.fields['device_type'] = _deviceType;
    final streamed = await request.send().timeout(timeout);
    final body = await streamed.stream.bytesToString().timeout(timeout);
    if (body.trim().isEmpty) {
      if (streamed.statusCode >= 400) return 'Could not record the punch.';
      return null;
    }
    final decoded = jsonDecode(body);
    if (decoded is! Map) return 'Could not read the studio response.';
    final message =
        decoded['message']?.toString() ?? 'Could not record the punch.';
    final failed = decoded['error'] == true || streamed.statusCode >= 400;
    if (failed) return message;
    return null;
  }

  /// The late-approval endpoint is not available yet.
  Future<String?> approveLatePunch({required String employeeId}) async {
    if (employeeId.trim().isEmpty) return 'Employee ID is missing.';
    return 'Late approval is not available yet.';
  }

  /// Sends one push notification to [deviceToken] through the studio API.
  Future<bool> sendNotification({
    required String deviceToken,
    required String title,
    required String message,
    String image = '',
    Map<String, String> payloadData = const {},
  }) async {
    final token = deviceToken.trim();
    if (token.isEmpty) return false;
    try {
      final response = await http
          .post(
            Uri.parse('${baseUrl}send_notification'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'device_token': token,
              'title': title,
              'message': message,
              'image': image,
              'payload_data': payloadData,
              'aps': 1,
            }),
          )
          .timeout(timeout);
      if (response.statusCode >= 400) {
        debugPrint(
          'Notification was not sent (${response.statusCode}): ${response.body}',
        );
        return false;
      }
      final trimmed = response.body.trimLeft();
      if (trimmed.startsWith('{')) {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map && decoded['error'] == true) {
          debugPrint('Notification was not sent: ${decoded['message']}');
          return false;
        }
      }
      return true;
    } on Object catch (error) {
      debugPrint('Notification was not sent: $error');
      return false;
    }
  }

  /// Sends the current device token. Returns false when the server rejects it.
  Future<bool> refreshFcm({
    required String token,
    required String employeeId,
    required String fcmToken,
    bool software = false,
  }) async {
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('${baseUrl}register_device'),
    );
    request.headers['Authorization'] = 'token $token';
    request.fields['token'] = token;
    request.fields['employee_id'] = employeeId;
    if (software) {
      request.fields['fcm_token_software'] = fcmToken;
    } else {
      request.fields['fcm_token'] = fcmToken;
    }
    request.fields['device_type'] = software
        ? (defaultTargetPlatform == TargetPlatform.macOS ? 'macos' : 'windows')
        : _deviceType;
    final streamed = await request.send().timeout(timeout);
    final body = await streamed.stream.bytesToString().timeout(timeout);
    final trimmed = body.trimLeft();
    final isJson = trimmed.startsWith('{') || trimmed.startsWith('[');
    Map? decoded;
    if (isJson && trimmed.isNotEmpty) {
      final value = jsonDecode(body);
      if (value is Map) decoded = value;
    }
    final accepted =
        streamed.statusCode < 400 &&
        decoded?['error'] != true &&
        (decoded == null || decoded['detail'] == null);
    if (trimmed.isEmpty) return streamed.statusCode < 400;
    if (!isJson) return false;
    return accepted;
  }

  String get _deviceType {
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'ios',
      TargetPlatform.android => 'android',
      _ => 'android',
    };
  }
}
