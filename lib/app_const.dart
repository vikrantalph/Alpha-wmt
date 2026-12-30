class StudioDepartment {
  const StudioDepartment({required this.name, this.leadId = ''});

  final String name;
  final String leadId;
}

abstract final class AppConst {
  static String appversion = '1.0.0';
  static String buildNumber = '2';

  /// Version the studio requires, stored as `app_version`, like `1.0.1.1`.
  static String requiredVersion = '';

  /// Desktop version the studio requires, stored as `software_version`.
  /// Empty until the studio config is loaded, so a cold start does not
  /// treat the placeholder as a required update.
  static String softwareVersion = '';

  /// Download page opened on Windows and macOS when the software version does not match.
  static const softwareUpdateUrl = 'https://thealphaagency-1e87c.web.app';

  static String get installedVersion => '$appversion.$buildNumber';

  /// Desktop software version for this build.
  static String installedSoftwareVersion = '1.0.3';

  /// True when the studio has set a version and this build is not that version
  static bool get needsUpdate => versionDiffers(requiredVersion);

  /// True when a desktop software version is set and this build is not that version.
  static bool get needsSoftwareUpdate =>
      versionDiffers(softwareVersion, installed: installedSoftwareVersion);

  static bool versionDiffers(String required, {String? installed}) {
    final value = required.trim();
    if (value.isEmpty) return false;
    return value != (installed ?? installedVersion);
  }

  static double allowedMeters = 100;
  static int companyStartHour = 10;
  static int companyStartMinute = 0;
  static int companyEndHour = 19;
  static int companyEndMinute = 0;

  /// Minutes after company start that still count as on time. 0 to 60.
  static int punchBufferMinutes = 0;
  static String adminPassword = '';
  static List<String> adminIds = const [];
  static List<String> projects = const [];

  /// Projects added from the Projects page, stored in `appconst/project`.
  static List<String> pageProjects = const [];

  /// Every project that can be chosen for a task.
  static List<String> get allProjects {
    final names = <String>[];
    for (final item in [...projects, ...pageProjects]) {
      final name = item.trim();
      if (name.isEmpty) continue;
      if (names.any((saved) => saved.toLowerCase() == name.toLowerCase())) {
        continue;
      }
      names.add(name);
    }
    return names;
  }

  static List<String> projectNamesOf(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is String && item.trim().isNotEmpty)
          item.trim()
        else if (item is Map &&
            item['name']?.toString().trim().isNotEmpty == true)
          item['name'].toString().trim(),
    ];
  }

  static List<StudioDepartment> departments = const [
    StudioDepartment(name: 'Tech'),
    StudioDepartment(name: 'Creative designer'),
    StudioDepartment(name: 'Client servicing'),
  ];

  static int get punchInHour =>
      _shift(companyStartHour, companyStartMinute, -10).$1;

  static int get punchInMinute =>
      _shift(companyStartHour, companyStartMinute, -10).$2;

  static int get punchOutHour =>
      _shift(companyEndHour, companyEndMinute, 10).$1;

  static int get punchOutMinute =>
      _shift(companyEndHour, companyEndMinute, 10).$2;

  static String get punchInLabel => _clock(punchInHour, punchInMinute);

  static String get punchOutLabel => _clock(punchOutHour, punchOutMinute);

  static String get companyStartLabel =>
      _clock(companyStartHour, companyStartMinute);

  /// True at company start and after. 10:00 is open. 9:59 is not.
  static bool companyHasStarted(DateTime now) {
    final open = DateTime(
      now.year,
      now.month,
      now.day,
      companyStartHour,
      companyStartMinute,
    );
    return !now.isBefore(open);
  }

  /// Company start plus the admin buffer. 10:15 is on time with a 15 min buffer.
  static DateTime onTimeUntil(DateTime day) {
    return DateTime(
      day.year,
      day.month,
      day.day,
      companyStartHour,
      companyStartMinute,
    ).add(Duration(minutes: punchBufferMinutes.clamp(0, 60).toInt()));
  }

  /// True when [now] is more than 15 minutes after the on-time cutoff.
  /// AT01 can punch in until 2 hours after company start.
  static bool punchInTooLate(DateTime now, {String employeeId = ''}) {
    final extended = employeeId.trim().toUpperCase() == 'AT01';
    final start = DateTime(
      now.year,
      now.month,
      now.day,
      companyStartHour,
      companyStartMinute,
    );
    final cutoff = extended
        ? start.add(const Duration(hours: 2))
        : onTimeUntil(now).add(const Duration(minutes: 15));
    return now.isAfter(cutoff);
  }

  static bool arrivedLate(DateTime start) {
    return start.isAfter(onTimeUntil(start));
  }

  static bool isAdmin(String employeeId) {
    final id = employeeId.trim().toUpperCase();
    if (id.isEmpty) return false;
    return adminIds.any((item) => item.trim().toUpperCase() == id);
  }

  /// Client servicing members can assign tasks to anyone in the studio.
  /// Creative team members can create projects, along with admins.
  static bool isCreativeTeam(String department) {
    return department.trim().toLowerCase().contains('creative');
  }

  static bool isClientServicing(String department) {
    return department.trim().toLowerCase().startsWith('client serv');
  }

  static void apply(Map<String, dynamic> data) {
    final timing = data['company_timing'];
    if (timing is Map) {
      final start = _parseClock(timing['start'] ?? timing['punch_in']);
      final end = _parseClock(timing['end'] ?? timing['punch_out']);
      if (start != null) {
        companyStartHour = start.$1;
        companyStartMinute = start.$2;
      }
      if (end != null) {
        companyEndHour = end.$1;
        companyEndMinute = end.$2;
      }
      final buffer = _parseBuffer(
        timing['buffer'] ?? timing['buffer_minutes'] ?? timing['buffer_time'],
      );
      if (buffer != null) punchBufferMinutes = buffer;
    }
    final topBuffer = _parseBuffer(
      data['buffer_minutes'] ?? data['punch_buffer'] ?? data['buffer_time'],
    );
    if (topBuffer != null) punchBufferMinutes = topBuffer;
    final password = data['admin_password'];
    if (password is String) adminPassword = password;
    final version = data['app_version'];
    if (version is String) requiredVersion = version.trim();
    final software = data['software_version'];
    if (software is String) softwareVersion = software.trim();
    final ids = data['admin_ids'];
    if (ids is List) {
      adminIds = [
        for (final id in ids)
          if (id.toString().trim().isNotEmpty) id.toString().trim(),
      ];
    }
    final rawProjects = data['projects'];
    if (rawProjects is List) {
      projects = [
        for (final item in rawProjects)
          if (item is String && item.trim().isNotEmpty)
            item.trim()
          else if (item is Map &&
              item['name']?.toString().trim().isNotEmpty == true)
            item['name'].toString().trim(),
      ];
    }
    final rawDepartments = data['departments'];
    if (rawDepartments is List) {
      departments = [
        for (final item in rawDepartments)
          if (item is Map && item['name']?.toString().trim().isNotEmpty == true)
            StudioDepartment(
              name: item['name'].toString().trim(),
              leadId: item['lead_id']?.toString().trim() ?? '',
            ),
      ];
    }
    final coverage = data['area_coverage'];
    if (coverage is num && coverage > 0) {
      allowedMeters = coverage.toDouble();
    } else if (coverage != null) {
      final parsed = double.tryParse(coverage.toString());
      if (parsed != null && parsed > 0) allowedMeters = parsed;
    }
  }

  static (int, int) _shift(int hour, int minute, int deltaMinutes) {
    final total = (hour * 60 + minute + deltaMinutes) % (24 * 60);
    final wrapped = total < 0 ? total + 24 * 60 : total;
    return (wrapped ~/ 60, wrapped % 60);
  }

  static int? _parseBuffer(Object? raw) {
    if (raw == null) return null;
    final parsed = raw is num
        ? raw.round()
        : int.tryParse(raw.toString().trim());
    if (parsed == null) return null;
    if (parsed < 0) return 0;
    if (parsed > 60) return 60;
    return parsed;
  }

  static (int, int)? _parseClock(Object? raw) {
    final text = raw?.toString().trim().toLowerCase() ?? '';
    if (text.isEmpty) return null;
    final match = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(text);
    if (match == null) return null;
    var hour = int.tryParse(match.group(1)!);
    final minute = int.tryParse(match.group(2)!);
    if (hour == null || minute == null || minute > 59) return null;
    final afternoon = text.contains('pm');
    final morning = text.contains('am');
    if (afternoon && hour < 12) hour += 12;
    if (morning && hour == 12) hour = 0;
    if (hour > 23) return null;
    return (hour, minute);
  }

  static String _clock(int hour, int minute) {
    final period = hour >= 12 ? 'PM' : 'AM';
    final shown = hour % 12 == 0 ? 12 : hour % 12;
    final minutes = minute.toString().padLeft(2, '0');
    return '$shown:$minutes $period';
  }
}
