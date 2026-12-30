import 'package:cloud_firestore/cloud_firestore.dart';

import 'project_directory.dart';

/// Reads a stored task date from a timestamp, a date, or an ISO string.
DateTime? readStoredDate(Object? raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  if (raw is Timestamp) return raw.toDate();
  final text = raw.toString().trim();
  if (text.isEmpty || text == 'null') return null;
  return DateTime.tryParse(text);
}

/// Saves a task day without a time, so the calendar day stays the same.
String storedDateStamp(DateTime value) {
  final local = value.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '${local.year}-$month-$day';
}

class ProjectTeamMember {
  const ProjectTeamMember({required this.id, required this.name});

  final String id;
  final String name;

  Map<String, Object?> toMap() => {'id': id, 'name': name};

  static ProjectTeamMember? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    final name = raw['name']?.toString() ?? '';
    if (id.isEmpty && name.isEmpty) return null;
    return ProjectTeamMember(id: id, name: name);
  }
}

/// A task created from a project, with dates, a status, and a team.
class ProjectTask {
  const ProjectTask({
    required this.id,
    required this.projectId,
    required this.project,
    required this.heading,
    required this.startDate,
    required this.endDate,
    required this.description,
    required this.active,
    required this.teams,
    required this.members,
    this.createdAt,
  });

  final String id;
  final String projectId;
  final String project;
  final String heading;
  final DateTime startDate;
  final DateTime endDate;
  final String description;
  final bool active;
  final List<String> teams;
  final List<ProjectTeamMember> members;
  final DateTime? createdAt;

  String get statusLabel => active ? 'Active' : 'Inactive';

  Map<String, Object?> toMap() => {
    'id': id,
    'project_id': projectId,
    'project': project,
    'heading': heading,
    'start_date': storedDateStamp(startDate),
    'end_date': storedDateStamp(endDate),
    'description': description,
    'status': active ? 'active' : 'inactive',
    'teams': teams,
    'team_members': [for (final member in members) member.toMap()],
    'created_at': (createdAt ?? DateTime.now()).toIso8601String(),
  };

  static ProjectTask? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final heading = raw['heading']?.toString().trim() ?? '';
    if (heading.isEmpty) return null;
    final start = readStoredDate(raw['start_date']) ?? DateTime.now();
    final members = raw['team_members'];
    final teams = raw['teams'];
    return ProjectTask(
      id: raw['id']?.toString() ?? '',
      projectId: raw['project_id']?.toString() ?? '',
      project: raw['project']?.toString() ?? '',
      heading: heading,
      startDate: start,
      endDate: readStoredDate(raw['end_date']) ?? start,
      description: raw['description']?.toString() ?? '',
      active: raw['status']?.toString() != 'inactive',
      teams: [
        if (teams is List)
          for (final team in teams)
            if (team.toString().trim().isNotEmpty) team.toString().trim(),
      ],
      members: [
        if (members is List)
          for (final member in members) ?ProjectTeamMember.fromMap(member),
      ],
      createdAt: DateTime.tryParse('${raw['created_at']}'),
    );
  }

  /// True when [employeeId] is selected on this task, or belongs to a
  /// team selected on this task.
  bool tags({required String employeeId, required String department}) {
    final id = employeeId.trim().toUpperCase();
    if (id.isNotEmpty &&
        members.any((member) => member.id.trim().toUpperCase() == id)) {
      return true;
    }
    final team = department.trim().toLowerCase();
    if (team.isEmpty || members.isNotEmpty) return false;
    return teams.any((item) => item.trim().toLowerCase() == team);
  }

  bool belongsTo(ProjectRecord record) {
    if (projectId.isNotEmpty && record.id.isNotEmpty) {
      return projectId == record.id;
    }
    return project.trim().toLowerCase() == record.name.trim().toLowerCase();
  }
}

/// Project tasks are stored in `appconst/project`, in `project_tasks`.
abstract final class ProjectTaskDirectory {
  static final _projects = FirebaseFirestore.instance
      .collection('appconst')
      .doc('project');

  static Future<List<ProjectTask>> loadAll() async {
    DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await _projects.get(const GetOptions(source: Source.server));
    } on Object {
      snapshot = await _projects.get(const GetOptions(source: Source.cache));
    }
    final raw = snapshot.data()?['project_tasks'];
    return [
      if (raw is List)
        for (final item in raw) ?ProjectTask.fromMap(item),
    ];
  }

  static Future<List<ProjectTask>> loadFor(ProjectRecord project) async {
    DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await _projects.get(const GetOptions(source: Source.server));
    } on Object {
      snapshot = await _projects.get(const GetOptions(source: Source.cache));
    }
    final raw = snapshot.data()?['project_tasks'];
    final tasks = <ProjectTask>[
      if (raw is List)
        for (final item in raw)
          if (ProjectTask.fromMap(item) case final task?)
            if (task.belongsTo(project)) task,
    ];
    tasks.sort((a, b) => b.startDate.compareTo(a.startDate));
    return tasks;
  }

  static Future<void> add(ProjectTask task) async {
    await _projects.set({
      'project_tasks': FieldValue.arrayUnion([task.toMap()]),
    }, SetOptions(merge: true));
  }

  static Future<void> update({
    required ProjectTask previous,
    required ProjectTask task,
  }) async {
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_projects);
      final raw = snapshot.data()?['project_tasks'];
      final tasks = <Map<String, Object?>>[];
      var replaced = false;
      if (raw is List) {
        for (final item in raw) {
          if (item is! Map) continue;
          final current = ProjectTask.fromMap(item);
          if (current == null) continue;
          final sameId = previous.id.isNotEmpty && current.id == previous.id;
          final sameLegacy =
              previous.id.isEmpty &&
              current.id.isEmpty &&
              current.heading == previous.heading &&
              current.project == previous.project &&
              current.createdAt == previous.createdAt;
          if (!replaced && (sameId || sameLegacy)) {
            tasks.add(task.toMap());
            replaced = true;
          } else {
            tasks.add(Map<String, Object?>.from(item));
          }
        }
      }
      if (!replaced) tasks.add(task.toMap());
      transaction.set(_projects, {
        'project_tasks': tasks,
      }, SetOptions(merge: true));
    });
  }

  /// Removes [task] and the board cards, history, and column tags that belong
  /// to it.
  static Future<void> remove(ProjectTask task) async {
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_projects);
      final data = snapshot.data() ?? const <String, dynamic>{};

      bool sameProjectTask(Map item) {
        final current = ProjectTask.fromMap(item);
        if (current == null) return false;
        final sameId = task.id.isNotEmpty && current.id == task.id;
        final sameLegacy =
            task.id.isEmpty &&
            current.id.isEmpty &&
            current.heading == task.heading &&
            current.project == task.project &&
            current.createdAt == task.createdAt;
        return sameId || sameLegacy;
      }

      bool boardBelongs(Map item) {
        final id = item['project_task_id']?.toString() ?? '';
        if (task.id.isNotEmpty && id.isNotEmpty) return id == task.id;
        final heading = item['project_task']?.toString().trim().toLowerCase();
        final project = item['project']?.toString().trim().toLowerCase();
        return heading == task.heading.trim().toLowerCase() &&
            project == task.project.trim().toLowerCase();
      }

      List<Map<String, Object?>> kept(Object? raw, bool Function(Map) drop) {
        return [
          if (raw is List)
            for (final item in raw)
              if (item is Map && !drop(item)) Map<String, Object?>.from(item),
        ];
      }

      transaction.set(_projects, {
        'project_tasks': kept(data['project_tasks'], sameProjectTask),
        'task_manager_items': kept(data['task_manager_items'], boardBelongs),
        'task_manager_history': kept(
          data['task_manager_history'],
          boardBelongs,
        ),
        'task_manager_column_tags': kept(
          data['task_manager_column_tags'],
          boardBelongs,
        ),
      }, SetOptions(merge: true));
    });
  }
}
