import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/workforce.dart';
import '../api/studio_api.dart';

class SessionStore {
  static const employeeIdKey = 'employee_id';
  static const loginKey = 'login_by_id';
  static const dailyKey = 'daily_times';
  static const missedNoticeKey = 'missed_punch_notice';
  static const mockBanKey = 'mock_location_ban';
  static const activitySeenKey = 'activity_seen_at';

  Future<void> saveLogin(StaffAccount account) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(employeeIdKey, account.employeeId);
    await prefs.setString(loginKey, jsonEncode(account.toJson()));
  }

  Future<String?> readEmployeeId() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(employeeIdKey);
    if (id == null || id.isEmpty) return null;
    return id;
  }

  Future<StaffAccount?> readLogin() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(loginKey);
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final account = StaffAccount.fromJson(decoded);
    if (account.employeeId.isEmpty || account.token.isEmpty) return null;
    return account;
  }

  Future<void> clearLogin() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(loginKey);
  }

  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(employeeIdKey);
    await prefs.remove(loginKey);
    await prefs.remove(dailyKey);
    await prefs.remove(missedNoticeKey);
    await prefs.remove(mockBanKey);
    await prefs.remove(activitySeenKey);
  }

  /// When this person last opened the Activity tab.
  Future<DateTime?> readActivitySeen(String employeeId) async {
    final all = await _readActivitySeen();
    return all[employeeId.trim().toUpperCase()];
  }

  Future<void> saveActivitySeen(String employeeId, DateTime at) async {
    final all = await _readActivitySeen();
    all[employeeId.trim().toUpperCase()] = at;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      activitySeenKey,
      jsonEncode({
        for (final entry in all.entries)
          entry.key: entry.value.toIso8601String(),
      }),
    );
  }

  Future<Map<String, DateTime>> _readActivitySeen() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(activitySeenKey);
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    final result = <String, DateTime>{};
    for (final entry in decoded.entries) {
      final at = DateTime.tryParse('${entry.value}');
      if (at == null) continue;
      result[entry.key.toString().toUpperCase()] = at;
    }
    return result;
  }

  Future<DateTime?> readMockBan(String employeeId) async {
    final all = await _readMockBans();
    final until = all[employeeId];
    if (until == null || !until.isAfter(DateTime.now())) return null;
    return until;
  }

  Future<void> saveMockBan(String employeeId, DateTime until) async {
    final all = await _readMockBans();
    all[employeeId] = until;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      mockBanKey,
      jsonEncode({
        for (final entry in all.entries)
          entry.key: entry.value.toIso8601String(),
      }),
    );
  }

  Future<Map<String, DateTime>> _readMockBans() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(mockBanKey);
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    final result = <String, DateTime>{};
    for (final entry in decoded.entries) {
      final until = DateTime.tryParse('${entry.value}');
      if (until == null) continue;
      result[entry.key.toString()] = until;
    }
    return result;
  }

  Future<Map<DateTime, List<Shift>>> readDaily(String employeeId) async {
    final all = await _readAllDaily();
    return all[employeeId] ?? {};
  }

  Future<void> saveDaily(
    String employeeId,
    Map<DateTime, List<Shift>> days,
  ) async {
    final all = await _readAllDaily();
    all[employeeId] = days;
    final encoded = <String, Map<String, List<Map<String, Object?>>>>{};
    for (final person in all.entries) {
      final byDay = <String, List<Map<String, Object?>>>{};
      for (final day in person.value.entries) {
        byDay[_dayKey(day.key)] = [
          for (final shift in day.value)
            {
              'in': shift.start.toIso8601String(),
              'out': shift.end?.toIso8601String(),
              'missed': shift.missedOut,
            },
        ];
      }
      encoded[person.key] = byDay;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(dailyKey, jsonEncode(encoded));
  }

  Future<Map<String, Map<DateTime, List<Shift>>>> _readAllDaily() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(dailyKey);
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    final result = <String, Map<DateTime, List<Shift>>>{};
    for (final person in decoded.entries) {
      final daysRaw = person.value;
      if (daysRaw is! Map) continue;
      final days = <DateTime, List<Shift>>{};
      for (final day in daysRaw.entries) {
        final date = _dayFromKey(day.key.toString());
        if (date == null || day.value is! List) continue;
        final shifts = <Shift>[];
        for (final item in day.value as List) {
          if (item is! Map) continue;
          final start = DateTime.tryParse('${item['in']}');
          if (start == null) continue;
          final outRaw = item['out'];
          final end = outRaw == null ? null : DateTime.tryParse('$outRaw');
          shifts.add(
            Shift(start: start, end: end, missedOut: item['missed'] == true),
          );
        }
        if (shifts.isNotEmpty) days[date] = shifts;
      }
      result[person.key.toString()] = days;
    }
    return result;
  }

  static String _dayKey(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  Future<Shift?> readMissedNotice(String employeeId) async {
    final all = await _readNotices();
    return all[employeeId];
  }

  Future<void> saveMissedNotice(String employeeId, Shift shift) async {
    final end = shift.end;
    if (end == null) return;
    final all = await _readNotices();
    all[employeeId] = Shift(start: shift.start, end: end, missedOut: true);
    await _writeNotices(all);
  }

  Future<void> clearMissedNotice(String employeeId) async {
    final all = await _readNotices();
    all.remove(employeeId);
    await _writeNotices(all);
  }

  Future<Map<String, Shift>> _readNotices() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(missedNoticeKey);
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    final result = <String, Shift>{};
    for (final entry in decoded.entries) {
      final item = entry.value;
      if (item is! Map) continue;
      final start = DateTime.tryParse('${item['in']}');
      final end = DateTime.tryParse('${item['out']}');
      if (start == null || end == null) continue;
      result[entry.key.toString()] = Shift(
        start: start,
        end: end,
        missedOut: true,
      );
    }
    return result;
  }

  Future<void> _writeNotices(Map<String, Shift> notices) async {
    final prefs = await SharedPreferences.getInstance();
    if (notices.isEmpty) {
      await prefs.remove(missedNoticeKey);
      return;
    }
    final encoded = {
      for (final entry in notices.entries)
        entry.key: {
          'in': entry.value.start.toIso8601String(),
          'out': entry.value.end?.toIso8601String(),
        },
    };
    await prefs.setString(missedNoticeKey, jsonEncode(encoded));
  }

  static DateTime? _dayFromKey(String key) {
    final parts = key.split('-');
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    return DateTime(year, month, day);
  }
}
