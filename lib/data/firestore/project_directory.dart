import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import '../../app_const.dart';

class ProjectCompany {
  const ProjectCompany({required this.id, required this.name});

  final String id;
  final String name;
}

const projectCompanies = [
  ProjectCompany(id: 'C1', name: 'The Alpha Agency'),
  ProjectCompany(id: 'c2', name: 'Swarnakarshan Labs'),
];

class ProjectFile {
  const ProjectFile({
    required this.name,
    required this.url,
    this.size = 0,
    this.label = '',
    this.note = '',
    this.addedById = '',
    this.addedByName = '',
  });

  /// The file name on disk.
  final String name;
  final String url;
  final int size;

  /// Name given by the user, such as "Assets".
  final String label;

  final String note;

  /// Who added the file from the Related files panel.
  final String addedById;
  final String addedByName;

  Map<String, Object?> toMap() => {
    'name': name,
    'url': url,
    'size': size,
    'label': label,
    if (note.isNotEmpty) 'note': note,
    if (addedById.isNotEmpty) 'added_by_id': addedById,
    if (addedByName.isNotEmpty) 'added_by_name': addedByName,
  };

  static ProjectFile? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name']?.toString() ?? '';
    final url = raw['url']?.toString() ?? '';
    if (name.isEmpty && url.isEmpty) return null;
    final size = raw['size'];
    return ProjectFile(
      name: name,
      url: url,
      size: size is num ? size.toInt() : 0,
      label: raw['label']?.toString().trim() ?? '',
      note: raw['note']?.toString().trim() ?? '',
      addedById: raw['added_by_id']?.toString().trim() ?? '',
      addedByName: raw['added_by_name']?.toString().trim() ?? '',
    );
  }
}

class ProjectRecord {
  const ProjectRecord({
    required this.id,
    required this.name,
    required this.companyId,
    required this.company,
    required this.client,
    required this.type,
    required this.description,
    required this.files,
    this.createdAt,
    this.createdById = '',
    this.createdByName = '',
    this.handledById = '',
    this.handledByName = '',
  });

  final String id;
  final String name;
  final String companyId;
  final String company;
  final String client;
  final String type;
  final String description;
  final List<ProjectFile> files;
  final DateTime? createdAt;

  /// Person who added the project.
  final String createdById;
  final String createdByName;

  /// Person responsible for the project. Set to the creator when the
  /// client servicing team adds the project. An admin can change it.
  final String handledById;
  final String handledByName;

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'company_id': companyId,
    'company': company,
    'client': client,
    'project_type': type,
    'description': description,
    'files': [for (final file in files) file.toMap()],
    'created_at': (createdAt ?? DateTime.now()).toIso8601String(),
    'created_by_id': createdById,
    'created_by_name': createdByName,
    'handled_by_id': handledById,
    'handled_by_name': handledByName,
  };

  ProjectRecord withFiles(List<ProjectFile> files) => ProjectRecord(
    id: id,
    name: name,
    companyId: companyId,
    company: company,
    client: client,
    type: type,
    description: description,
    files: files,
    createdAt: createdAt,
    createdById: createdById,
    createdByName: createdByName,
    handledById: handledById,
    handledByName: handledByName,
  );

  static ProjectRecord fromMap(Map<dynamic, dynamic> raw) {
    final files = raw['files'];
    return ProjectRecord(
      id: raw['id']?.toString() ?? '',
      name: raw['name']?.toString().trim() ?? '',
      companyId: raw['company_id']?.toString() ?? '',
      company: raw['company']?.toString() ?? '',
      client: raw['client']?.toString() ?? '',
      type: raw['project_type']?.toString() ?? '',
      description: raw['description']?.toString() ?? '',
      files: [
        if (files is List)
          for (final file in files) ?ProjectFile.fromMap(file),
      ],
      createdAt: DateTime.tryParse('${raw['created_at']}'),
      createdById: raw['created_by_id']?.toString().trim() ?? '',
      createdByName: raw['created_by_name']?.toString().trim() ?? '',
      handledById: raw['handled_by_id']?.toString().trim() ?? '',
      handledByName: raw['handled_by_name']?.toString().trim() ?? '',
    );
  }
}

/// Projects and clients created from the Projects page.
/// Projects are stored in `appconst/project` and clients in `appconst/client`.
abstract final class ProjectDirectory {
  static final _projects = FirebaseFirestore.instance
      .collection('appconst')
      .doc('project');
  static final _clients = FirebaseFirestore.instance
      .collection('appconst')
      .doc('client');

  static const maxFileBytes = 1024 * 1024 * 1024;

  static Future<DocumentSnapshot<Map<String, dynamic>>> _get(
    DocumentReference<Map<String, dynamic>> ref,
  ) async {
    try {
      return await ref.get(const GetOptions(source: Source.server));
    } on Object {
      return ref.get(const GetOptions(source: Source.cache));
    }
  }

  static Future<List<ProjectRecord>> loadProjects() async {
    final snapshot = await _get(_projects);
    final data = snapshot.data() ?? const <String, dynamic>{};
    final records = <ProjectRecord>[];
    final rawRecords = data['records'];
    if (rawRecords is List) {
      for (final item in rawRecords) {
        if (item is Map) records.add(ProjectRecord.fromMap(item));
      }
    }
    final names = AppConst.projectNamesOf(data['projects']);
    AppConst.pageProjects = [
      ...names,
      for (final record in records)
        if (record.name.isNotEmpty &&
            !names.any(
              (name) => name.toLowerCase() == record.name.toLowerCase(),
            ))
          record.name,
    ];
    for (final name in names) {
      if (records.any(
        (record) => record.name.toLowerCase() == name.toLowerCase(),
      )) {
        continue;
      }
      records.add(
        ProjectRecord(
          id: '',
          name: name,
          companyId: '',
          company: '',
          client: '',
          type: '',
          description: '',
          files: const [],
        ),
      );
    }
    records.sort((a, b) {
      final left = a.createdAt;
      final right = b.createdAt;
      if (left == null && right == null) return 0;
      if (left == null) return 1;
      if (right == null) return -1;
      return right.compareTo(left);
    });
    return records;
  }

  static Future<List<String>> loadClients() async {
    final snapshot = await _get(_clients);
    return AppConst.projectNamesOf(snapshot.data()?['clients']);
  }

  static Future<void> addClient(String name) async {
    final client = name.trim();
    if (client.isEmpty) return;
    await _clients.set({
      'clients': FieldValue.arrayUnion([client]),
    }, SetOptions(merge: true));
  }

  static Future<void> saveProject(ProjectRecord record) async {
    await _projects.set({
      'projects': FieldValue.arrayUnion([record.name]),
      'records': FieldValue.arrayUnion([record.toMap()]),
    }, SetOptions(merge: true));
    if (!AppConst.pageProjects.any(
      (item) => item.toLowerCase() == record.name.toLowerCase(),
    )) {
      AppConst.pageProjects = [...AppConst.pageProjects, record.name];
    }
  }

  /// Replaces an existing project in `appconst/project`.
  /// A project that was saved only as a name becomes a full record.
  static Future<void> updateProject({
    required ProjectRecord previous,
    required ProjectRecord record,
  }) async {
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_projects);
      final data = snapshot.data() ?? const <String, dynamic>{};
      final records = <Map<String, Object?>>[];
      final rawRecords = data['records'];
      var replaced = false;
      if (rawRecords is List) {
        for (final item in rawRecords) {
          if (item is! Map) continue;
          final current = ProjectRecord.fromMap(item);
          final same = previous.id.isNotEmpty
              ? current.id == previous.id
              : current.id.isEmpty &&
                    current.name.toLowerCase() == previous.name.toLowerCase();
          if (same && !replaced) {
            // Keep files other people added after [previous] was read.
            final known = {
              for (final file in [...previous.files, ...record.files]) file.url,
            };
            records.add(
              record.withFiles([
                ...record.files,
                for (final file in current.files)
                  if (!known.contains(file.url)) file,
              ]).toMap(),
            );
            replaced = true;
          } else {
            records.add(current.toMap());
          }
        }
      }
      if (!replaced) records.add(record.toMap());

      final names = <String>[
        for (final item in records)
          if ((item['name']?.toString().trim() ?? '').isNotEmpty)
            item['name'].toString().trim(),
      ];
      for (final name in AppConst.projectNamesOf(data['projects'])) {
        if (name.toLowerCase() == previous.name.toLowerCase() &&
            !records.any(
              (item) =>
                  item['id']?.toString() != record.id &&
                  item['name']?.toString().trim().toLowerCase() ==
                      previous.name.toLowerCase(),
            )) {
          continue;
        }
        if (names.any((item) => item.toLowerCase() == name.toLowerCase())) {
          continue;
        }
        names.add(name);
      }
      transaction.set(_projects, {
        'projects': names,
        'records': records,
      }, SetOptions(merge: true));
    });

    if (previous.name.toLowerCase() != record.name.toLowerCase()) {
      final tasks = FirebaseFirestore.instance.collection('task');
      final linked = await tasks
          .where('project', isEqualTo: previous.name)
          .get();
      if (linked.docs.isNotEmpty) {
        final batch = FirebaseFirestore.instance.batch();
        for (final doc in linked.docs) {
          batch.update(doc.reference, {'project': record.name});
        }
        await batch.commit();
      }
    }
    lastUpdated = record;
    await loadProjects();
  }

  /// Adds [files] to the latest saved copy of [project].
  static Future<ProjectRecord> addFiles(
    ProjectRecord project,
    List<ProjectFile> files,
  ) {
    return FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_projects);
      final rawRecords = snapshot.data()?['records'];
      final records = <Map<String, Object?>>[];
      ProjectRecord? updated;
      if (rawRecords is List) {
        for (final item in rawRecords) {
          if (item is! Map) continue;
          final current = ProjectRecord.fromMap(item);
          final same = project.id.isNotEmpty
              ? current.id == project.id
              : current.name.toLowerCase() == project.name.toLowerCase();
          if (same && updated == null) {
            updated = current.withFiles([...current.files, ...files]);
            records.add({
              ...Map<String, Object?>.from(item),
              'files': updated.toMap()['files'],
            });
          } else {
            records.add(Map<String, Object?>.from(item));
          }
        }
      }
      if (updated == null) {
        if (project.id.isNotEmpty) {
          throw StateError('The project no longer exists.');
        }
        updated = project.withFiles(files);
        records.add(updated.toMap());
      }
      transaction.set(_projects, {'records': records}, SetOptions(merge: true));
      return updated;
    });
  }

  /// Removes [project] and the project tasks and board data that belong to it.
  static Future<void> removeProject(ProjectRecord project) async {
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_projects);
      final data = snapshot.data() ?? const <String, dynamic>{};

      bool sameProject(Map item) {
        final current = ProjectRecord.fromMap(item);
        if (project.id.isNotEmpty) return current.id == project.id;
        return current.id.isEmpty &&
            current.name.trim().toLowerCase() ==
                project.name.trim().toLowerCase();
      }

      final removedTaskIds = <String>{};
      bool taskBelongs(Map item) {
        final projectId = item['project_id']?.toString() ?? '';
        final name = item['project']?.toString().trim().toLowerCase() ?? '';
        final belongs = project.id.isNotEmpty && projectId.isNotEmpty
            ? projectId == project.id
            : name == project.name.trim().toLowerCase();
        if (!belongs) return false;
        final id = item['id']?.toString() ?? '';
        if (id.isNotEmpty) removedTaskIds.add(id);
        return true;
      }

      bool boardBelongs(Map item) {
        final taskId = item['project_task_id']?.toString() ?? '';
        if (taskId.isNotEmpty && removedTaskIds.contains(taskId)) return true;
        final name = item['project']?.toString().trim().toLowerCase() ?? '';
        return name.isNotEmpty &&
            name == project.name.trim().toLowerCase();
      }

      List<Map<String, Object?>> kept(Object? raw, bool Function(Map) drop) {
        return [
          if (raw is List)
            for (final item in raw)
              if (item is Map && !drop(item)) Map<String, Object?>.from(item),
        ];
      }

      final records = kept(data['records'], sameProject);
      // Collect task ids before filtering board rows.
      kept(data['project_tasks'], taskBelongs);
      transaction.set(_projects, {
        'projects': [
          for (final name in AppConst.projectNamesOf(data['projects']))
            if (name.toLowerCase() != project.name.trim().toLowerCase()) name,
        ],
        'records': records,
        'project_tasks': kept(data['project_tasks'], taskBelongs),
        'task_manager_items': kept(data['task_manager_items'], boardBelongs),
        'task_manager_history': kept(data['task_manager_history'], boardBelongs),
        'task_manager_column_tags': kept(
          data['task_manager_column_tags'],
          boardBelongs,
        ),
      }, SetOptions(merge: true));
    });
    AppConst.pageProjects = [
      for (final name in AppConst.pageProjects)
        if (name.toLowerCase() != project.name.trim().toLowerCase()) name,
    ];
  }

  /// The project most recently saved by an edit.
  static ProjectRecord? lastUpdated;

  static Future<ProjectFile> uploadFile({
    required String projectId,
    required String name,
    required String? path,
    required Stream<List<int>> Function() stream,
    required int size,
    required void Function(double progress) onProgress,
  }) async {
    final safeName = name.replaceAll(RegExp(r'[^\w.\- ]'), '_');
    final fileId = DateTime.now().microsecondsSinceEpoch.toString();
    final ref = FirebaseStorage.instance.ref(
      'project/$projectId/$fileId/${safeName.isEmpty ? 'file' : safeName}',
    );
    final metadata = SettableMetadata(
      contentDisposition:
          'attachment; filename="${safeName.replaceAll('"', '')}"',
    );
    final source = path == null ? null : File(path);
    final UploadTask task;
    if (source != null && await source.exists()) {
      task = ref.putFile(source, metadata);
    } else {
      final bytes = <int>[];
      await for (final chunk in stream()) {
        bytes.addAll(chunk);
      }
      task = ref.putData(Uint8List.fromList(bytes), metadata);
    }
    final subscription = task.snapshotEvents.listen((snapshot) {
      final total = snapshot.totalBytes;
      if (total <= 0) return;
      onProgress((snapshot.bytesTransferred / total).clamp(0, 1));
    });
    try {
      await task;
      onProgress(1);
      final url = await ref.getDownloadURL();
      return ProjectFile(name: name, url: url, size: size);
    } finally {
      await subscription.cancel();
    }
  }
}
