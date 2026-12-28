import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../app_const.dart';

class AppConstDirectory {
  static final _config = FirebaseFirestore.instance
      .collection('appconst')
      .doc('config');

  static final _project = FirebaseFirestore.instance
      .collection('appconst')
      .doc('project');

  /// Reads `appconst/config` and copies it into [AppConst].
  static Future<void> ensure() async {
    try {
      final existing = await _read();
      final data = existing.data() ?? const <String, dynamic>{};
      AppConst.apply(data);
      await _storeSoftwareVersion(data);
      await _dropUpdateLinks(data);
    } on Object catch (error, stack) {
      debugPrint('App constants were not loaded: $error\n$stack');
    }
    await loadPageProjects();
  }

  /// Keeps `software_version` in Firebase at this build when it is not set.
  static Future<void> _storeSoftwareVersion(Map<String, dynamic> data) async {
    final stored = data['software_version']?.toString().trim() ?? '';
    if (stored.isNotEmpty) return;
    final version = AppConst.installedSoftwareVersion;
    await _config.set({'software_version': version}, SetOptions(merge: true));
    AppConst.softwareVersion = version;
  }

  /// Update links stay in the app, not in Firebase.
  static Future<void> _dropUpdateLinks(Map<String, dynamic> data) async {
    if (!data.containsKey('windows_update_url') &&
        !data.containsKey('macos_update_url')) {
      return;
    }
    await _config.set({
      'windows_update_url': FieldValue.delete(),
      'macos_update_url': FieldValue.delete(),
    }, SetOptions(merge: true));
  }

  /// Reads projects saved from the Projects page in `appconst/project`.
  static Future<List<String>> loadPageProjects() async {
    try {
      DocumentSnapshot<Map<String, dynamic>> snapshot;
      try {
        snapshot = await _project.get(const GetOptions(source: Source.server));
      } on Object {
        snapshot = await _project.get(const GetOptions(source: Source.cache));
      }
      final names = [...AppConst.projectNamesOf(snapshot.data()?['projects'])];
      final records = snapshot.data()?['records'];
      if (records is List) {
        for (final record in records) {
          if (record is! Map) continue;
          final name = record['name']?.toString().trim() ?? '';
          if (name.isEmpty) continue;
          if (names.any((item) => item.toLowerCase() == name.toLowerCase())) {
            continue;
          }
          names.add(name);
        }
      }
      AppConst.pageProjects = names;
    } on Object catch (error, stack) {
      debugPrint('Projects were not loaded: $error\n$stack');
    }
    return AppConst.pageProjects;
  }

  /// Adds one project to `appconst/project`.
  static Future<void> addPageProject(String name) async {
    final project = name.trim();
    if (project.isEmpty) return;
    await _project.set({
      'projects': FieldValue.arrayUnion([project]),
    }, SetOptions(merge: true));
    if (!AppConst.pageProjects.any(
      (item) => item.toLowerCase() == project.toLowerCase(),
    )) {
      AppConst.pageProjects = [...AppConst.pageProjects, project];
    }
  }

  static Future<DocumentSnapshot<Map<String, dynamic>>> _read() async {
    try {
      return await _config.get(const GetOptions(source: Source.server));
    } on Object {
      return _config.get(const GetOptions(source: Source.cache));
    }
  }

  /// Writes the studio settings an admin edited.
  static Future<void> save({
    required int startHour,
    required int startMinute,
    required int endHour,
    required int endMinute,
    required int bufferMinutes,
    required String adminPassword,
    required String appVersion,
    required String softwareVersion,
    required List<String> adminIds,
    required double areaCoverage,
  }) async {
    final buffer = bufferMinutes.clamp(0, 60).toInt();
    final Map<String, dynamic> data = {
      'company_timing': {
        'start': _hhmm(startHour, startMinute),
        'end': _hhmm(endHour, endMinute),
        'buffer': buffer,
      },
      'admin_password': adminPassword,
      'app_version': appVersion.trim(),
      'software_version': softwareVersion.trim(),
      'windows_update_url': FieldValue.delete(),
      'macos_update_url': FieldValue.delete(),
      'admin_ids': adminIds,
      'area_coverage': areaCoverage,
    };
    await _config.set(data, SetOptions(merge: true));
    AppConst.apply(data);
  }

  static Future<void> saveProjects(List<String> projects) async {
    final data = {'projects': projects};
    await _config.set(data, SetOptions(merge: true));
    AppConst.apply(data);
  }

  static Future<void> saveDepartments(
    List<StudioDepartment> departments,
  ) async {
    final data = {
      'departments': [
        for (final item in departments)
          {'name': item.name, 'lead_id': item.leadId},
      ],
    };
    await _config.set(data, SetOptions(merge: true));
    AppConst.apply(data);
  }

  static String _hhmm(int hour, int minute) {
    final hours = hour.toString().padLeft(2, '0');
    final minutes = minute.toString().padLeft(2, '0');
    return '$hours:$minutes';
  }
}
