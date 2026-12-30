import 'package:cloud_firestore/cloud_firestore.dart';

import 'project_task_directory.dart';

/// Workflow columns on the project task manager board.
enum TaskManagerStage {
  clientServicing,
  designing,
  tech,
  internalTesting,
  finalReview,
  delivery,
}

String taskManagerStageLabel(TaskManagerStage stage) => switch (stage) {
  TaskManagerStage.clientServicing => 'Client servicing',
  TaskManagerStage.designing => 'Designing',
  TaskManagerStage.tech => 'Tech',
  TaskManagerStage.internalTesting => 'Internal Testing',
  TaskManagerStage.finalReview => 'Final Review',
  TaskManagerStage.delivery => 'Delivered',
};

TaskManagerStage taskManagerStageOf(Object? raw) {
  final value = raw?.toString() ?? '';
  for (final stage in TaskManagerStage.values) {
    if (stage.name == value) return stage;
  }
  return TaskManagerStage.clientServicing;
}

/// Where a project task sits on today's Tasks page for one person.
enum ProjectDailyBucket { ongoing, pending, done }

/// Forward moves finish that person's work. A move back keeps the task
/// pending for the person who sent it, and ongoing for the team that has it.
ProjectDailyBucket projectDailyBucket({
  required bool delivered,
  required bool current,
  required bool assigned,
  required TaskManagerStage stage,
  required Iterable<TaskManagerStage> historyStages,
}) {
  if (delivered) return ProjectDailyBucket.done;
  if (current || !assigned) return ProjectDailyBucket.ongoing;
  final sentBack = historyStages.any((item) => stage.index < item.index);
  if (sentBack) return ProjectDailyBucket.pending;
  return ProjectDailyBucket.done;
}

bool _sameDay(DateTime left, DateTime right) =>
    left.year == right.year &&
    left.month == right.month &&
    left.day == right.day;

bool _historyBelongsToItem(TaskManagerHistory entry, TaskManagerItem item) {
  if (entry.projectTaskId.isNotEmpty && item.projectTaskId.isNotEmpty) {
    if (entry.projectTaskId != item.projectTaskId) return false;
  } else if (entry.projectTask.trim().toLowerCase() !=
          item.projectTask.trim().toLowerCase() ||
      entry.project.trim().toLowerCase() != item.project.trim().toLowerCase()) {
    return false;
  }
  return entry.taskTitle.trim().toLowerCase() ==
      item.title.trim().toLowerCase();
}

/// When this task last moved to Delivered, if that move was recorded.
DateTime? taskDeliveredAt(
  TaskManagerItem item,
  Iterable<TaskManagerHistory> history,
) {
  DateTime? latest;
  for (final entry in history) {
    if (entry.action != 'moved' || entry.toStage != TaskManagerStage.delivery) {
      continue;
    }
    if (!_historyBelongsToItem(entry, item) || entry.createdAt == null)
      continue;
    if (latest == null || entry.createdAt!.isAfter(latest)) {
      latest = entry.createdAt;
    }
  }
  return latest;
}

/// Delivered tasks stay on today's list only when they were delivered today.
bool taskDeliveredToday({
  required TaskManagerItem item,
  required Iterable<TaskManagerHistory> history,
  required DateTime today,
  required bool datesIncludeToday,
}) {
  if (item.columns.first != TaskManagerStage.delivery) return false;
  final deliveredAt = taskDeliveredAt(item, history);
  if (deliveredAt != null) return _sameDay(deliveredAt, today);
  return datesIncludeToday;
}

/// An image, audio file, or other file attached to a note.
class TaskManagerNoteFile {
  const TaskManagerNoteFile({
    required this.name,
    required this.url,
    this.size = 0,
  });

  final String name;
  final String url;
  final int size;

  String get _lower => name.toLowerCase();

  bool get isImage => const [
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
    '.bmp',
  ].any(_lower.endsWith);

  bool get isAudio => const [
    '.mp3',
    '.m4a',
    '.wav',
    '.aac',
    '.ogg',
    '.oga',
    '.flac',
    '.opus',
    '.amr',
  ].any(_lower.endsWith);

  bool get isVideo => const [
    '.mp4',
    '.mov',
    '.m4v',
    '.avi',
    '.mkv',
    '.webm',
  ].any(_lower.endsWith);

  Map<String, Object?> toMap() => {'name': name, 'url': url, 'size': size};

  static TaskManagerNoteFile? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url']?.toString() ?? '';
    if (url.isEmpty) return null;
    final size = raw['size'];
    return TaskManagerNoteFile(
      name: raw['name']?.toString() ?? 'File',
      url: url,
      size: size is num ? size.toInt() : 0,
    );
  }
}

/// A note added to a task on the task manager board.
class TaskManagerNote {
  const TaskManagerNote({
    required this.id,
    required this.text,
    required this.authorId,
    required this.authorName,
    this.createdAt,
    this.files = const [],
  });

  final String id;
  final String text;
  final String authorId;
  final String authorName;
  final DateTime? createdAt;
  final List<TaskManagerNoteFile> files;

  Map<String, Object?> toMap() => {
    'id': id,
    'text': text,
    'author_id': authorId,
    'author_name': authorName,
    'created_at': (createdAt ?? DateTime.now()).toIso8601String(),
    'files': [for (final file in files) file.toMap()],
  };

  static TaskManagerNote? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final text = raw['text']?.toString().trim() ?? '';
    final files = [
      if (raw['files'] is List)
        for (final file in raw['files'] as List)
          ?TaskManagerNoteFile.fromMap(file),
    ];
    if (text.isEmpty && files.isEmpty) return null;
    return TaskManagerNote(
      id: raw['id']?.toString() ?? '',
      text: text,
      authorId: raw['author_id']?.toString() ?? '',
      authorName: raw['author_name']?.toString() ?? '',
      createdAt: DateTime.tryParse('${raw['created_at']}'),
      files: files,
    );
  }
}

/// A card on the task manager board of one project task.
class TaskManagerItem {
  const TaskManagerItem({
    required this.id,
    required this.projectTaskId,
    required this.projectTask,
    required this.project,
    required this.title,
    required this.description,
    required this.stage,
    this.createdAt,
    this.tagged = const [],
    this.startDate,
    this.endDate,
    this.departments = const [],
    this.priority = '',
    this.createdById = '',
    this.createdByName = '',
    this.notes = const [],
    this.assignmentHistory = const {},
  });

  /// People previously assigned to this task in each column.
  final Map<TaskManagerStage, List<ProjectTeamMember>> assignmentHistory;

  final List<TaskManagerNote> notes;

  /// The person who added this task for themselves.
  final String createdById;
  final String createdByName;

  /// Low, Medium, or High. Empty on tasks added before priority existed.
  final String priority;

  final DateTime? startDate;
  final DateTime? endDate;
  final List<TaskManagerStage> departments;

  /// People tagged on this card with @.
  final List<ProjectTeamMember> tagged;

  final String id;
  final String projectTaskId;
  final String projectTask;
  final String project;
  final String title;
  final String description;
  final TaskManagerStage stage;
  final DateTime? createdAt;

  bool belongsTo(ProjectTask task) {
    if (projectTaskId.isNotEmpty && task.id.isNotEmpty) {
      return projectTaskId == task.id;
    }
    return projectTask.trim().toLowerCase() ==
            task.heading.trim().toLowerCase() &&
        project.trim().toLowerCase() == task.project.trim().toLowerCase();
  }

  static const departmentStages = {
    TaskManagerStage.clientServicing,
    TaskManagerStage.designing,
    TaskManagerStage.tech,
    TaskManagerStage.internalTesting,
  };

  /// Columns that show this task.
  List<TaskManagerStage> get columns {
    if (departments.isNotEmpty && departmentStages.contains(stage)) {
      return [departments.first];
    }
    return [stage];
  }

  TaskManagerItem copyWith({
    TaskManagerStage? stage,
    List<TaskManagerStage>? departments,
    List<TaskManagerNote>? notes,
    String? title,
    DateTime? startDate,
    DateTime? endDate,
    String? priority,
    List<ProjectTeamMember>? tagged,
    Map<TaskManagerStage, List<ProjectTeamMember>>? assignmentHistory,
  }) {
    return TaskManagerItem(
      id: id,
      projectTaskId: projectTaskId,
      projectTask: projectTask,
      project: project,
      title: title ?? this.title,
      description: description,
      stage: stage ?? this.stage,
      createdAt: createdAt,
      tagged: tagged ?? this.tagged,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      departments: departments ?? this.departments,
      priority: priority ?? this.priority,
      createdById: createdById,
      createdByName: createdByName,
      notes: notes ?? this.notes,
      assignmentHistory: assignmentHistory ?? this.assignmentHistory,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'project_task_id': projectTaskId,
    'project_task': projectTask,
    'project': project,
    'title': title,
    'description': description,
    'stage': stage.name,
    'created_at': (createdAt ?? DateTime.now()).toIso8601String(),
    'tagged': [for (final person in tagged) person.toMap()],
    if (startDate != null) 'start_date': storedDateStamp(startDate!),
    if (endDate != null) 'end_date': storedDateStamp(endDate!),
    'departments': [for (final department in departments) department.name],
    if (priority.isNotEmpty) 'priority': priority,
    if (createdById.isNotEmpty) 'created_by_id': createdById,
    if (createdByName.isNotEmpty) 'created_by_name': createdByName,
    'notes': [for (final note in notes) note.toMap()],
    'assignment_history': {
      for (final entry in assignmentHistory.entries)
        entry.key.name: [for (final person in entry.value) person.toMap()],
    },
  };

  static TaskManagerItem? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final title = raw['title']?.toString().trim() ?? '';
    if (title.isEmpty) return null;
    return TaskManagerItem(
      id: raw['id']?.toString() ?? '',
      projectTaskId: raw['project_task_id']?.toString() ?? '',
      projectTask: raw['project_task']?.toString() ?? '',
      project: raw['project']?.toString() ?? '',
      title: title,
      description: raw['description']?.toString() ?? '',
      stage: taskManagerStageOf(raw['stage']),
      createdAt: DateTime.tryParse('${raw['created_at']}'),
      tagged: [
        if (raw['tagged'] is List)
          for (final person in raw['tagged'] as List)
            ?ProjectTeamMember.fromMap(person),
      ],
      startDate: readStoredDate(raw['start_date']),
      endDate: readStoredDate(raw['end_date']),
      departments: [
        if (raw['departments'] is List)
          for (final department in raw['departments'] as List)
            if (TaskManagerStage.values.any(
              (stage) => stage.name == department.toString(),
            ))
              taskManagerStageOf(department),
      ],
      priority: raw['priority']?.toString() ?? '',
      createdById: raw['created_by_id']?.toString() ?? '',
      createdByName: raw['created_by_name']?.toString() ?? '',
      notes: [
        if (raw['notes'] is List)
          for (final note in raw['notes'] as List)
            ?TaskManagerNote.fromMap(note),
      ],
      assignmentHistory: {
        if (raw['assignment_history'] is Map)
          for (final entry in (raw['assignment_history'] as Map).entries)
            if (TaskManagerStage.values.any(
              (stage) => stage.name == entry.key.toString(),
            ))
              taskManagerStageOf(entry.key): [
                if (entry.value is List)
                  for (final person in entry.value as List)
                    ?ProjectTeamMember.fromMap(person),
              ],
      },
    );
  }
}

/// People tagged on one column of a project task's board.
class TaskManagerColumnTags {
  const TaskManagerColumnTags({
    required this.projectTaskId,
    required this.projectTask,
    required this.project,
    required this.stage,
    required this.people,
    this.removedHandlerId = '',
  });

  final String projectTaskId;
  final String projectTask;
  final String project;
  final TaskManagerStage stage;
  final List<ProjectTeamMember> people;

  /// The handled-by person an admin removed from Client servicing.
  final String removedHandlerId;

  bool belongsTo(ProjectTask task) {
    if (projectTaskId.isNotEmpty && task.id.isNotEmpty) {
      return projectTaskId == task.id;
    }
    return projectTask.trim().toLowerCase() ==
            task.heading.trim().toLowerCase() &&
        project.trim().toLowerCase() == task.project.trim().toLowerCase();
  }

  Map<String, Object?> toMap() => {
    'project_task_id': projectTaskId,
    'project_task': projectTask,
    'project': project,
    'stage': stage.name,
    'people': [for (final person in people) person.toMap()],
    if (removedHandlerId.isNotEmpty) 'removed_handler_id': removedHandlerId,
  };

  static TaskManagerColumnTags? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final people = raw['people'];
    return TaskManagerColumnTags(
      projectTaskId: raw['project_task_id']?.toString() ?? '',
      projectTask: raw['project_task']?.toString() ?? '',
      project: raw['project']?.toString() ?? '',
      stage: taskManagerStageOf(raw['stage']),
      people: [
        if (people is List)
          for (final person in people) ?ProjectTeamMember.fromMap(person),
      ],
      removedHandlerId: raw['removed_handler_id']?.toString() ?? '',
    );
  }
}

/// One action on the task manager board: a task was added, moved, edited,
/// deleted, or a note was added.
class TaskManagerHistory {
  const TaskManagerHistory({
    required this.id,
    required this.projectTaskId,
    required this.projectTask,
    required this.project,
    required this.action,
    required this.taskTitle,
    required this.actorId,
    required this.actorName,
    this.fromStage,
    this.toStage,
    this.detail = '',
    this.createdAt,
  });

  /// added, moved, edited, deleted, or note.
  final String action;

  final String id;
  final String projectTaskId;
  final String projectTask;
  final String project;
  final String taskTitle;
  final String actorId;
  final String actorName;
  final TaskManagerStage? fromStage;
  final TaskManagerStage? toStage;
  final String detail;
  final DateTime? createdAt;

  bool belongsTo(ProjectTask task) {
    if (projectTaskId.isNotEmpty && task.id.isNotEmpty) {
      return projectTaskId == task.id;
    }
    return projectTask.trim().toLowerCase() ==
            task.heading.trim().toLowerCase() &&
        project.trim().toLowerCase() == task.project.trim().toLowerCase();
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'project_task_id': projectTaskId,
    'project_task': projectTask,
    'project': project,
    'action': action,
    'task_title': taskTitle,
    'actor_id': actorId,
    'actor_name': actorName,
    if (fromStage != null) 'from_stage': fromStage!.name,
    if (toStage != null) 'to_stage': toStage!.name,
    if (detail.isNotEmpty) 'detail': detail,
    'created_at': (createdAt ?? DateTime.now()).toIso8601String(),
  };

  static TaskManagerHistory? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final action = raw['action']?.toString() ?? '';
    if (action.isEmpty) return null;
    TaskManagerStage? stage(Object? value) {
      final name = value?.toString() ?? '';
      if (!TaskManagerStage.values.any((item) => item.name == name)) {
        return null;
      }
      return taskManagerStageOf(name);
    }

    return TaskManagerHistory(
      id: raw['id']?.toString() ?? '',
      projectTaskId: raw['project_task_id']?.toString() ?? '',
      projectTask: raw['project_task']?.toString() ?? '',
      project: raw['project']?.toString() ?? '',
      action: action,
      taskTitle: raw['task_title']?.toString() ?? '',
      actorId: raw['actor_id']?.toString() ?? '',
      actorName: raw['actor_name']?.toString() ?? '',
      fromStage: stage(raw['from_stage']),
      toStage: stage(raw['to_stage']),
      detail: raw['detail']?.toString() ?? '',
      createdAt: DateTime.tryParse('${raw['created_at']}'),
    );
  }

  static TaskManagerHistory forItem(
    TaskManagerItem item, {
    required String action,
    required String actorId,
    required String actorName,
    TaskManagerStage? fromStage,
    TaskManagerStage? toStage,
    String detail = '',
    String? id,
  }) {
    return TaskManagerHistory(
      id: id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      projectTaskId: item.projectTaskId,
      projectTask: item.projectTask,
      project: item.project,
      action: action,
      taskTitle: item.title,
      actorId: actorId,
      actorName: actorName,
      fromStage: fromStage,
      toStage: toStage,
      detail: detail,
      createdAt: DateTime.now(),
    );
  }
}

/// Task manager cards are stored in `appconst/project`, in
/// `task_manager_items`.
abstract final class TaskManagerDirectory {
  static final _projects = FirebaseFirestore.instance
      .collection('appconst')
      .doc('project');

  static Future<List<TaskManagerItem>> loadAll() async {
    DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await _projects.get(const GetOptions(source: Source.server));
    } on Object {
      snapshot = await _projects.get(const GetOptions(source: Source.cache));
    }
    final raw = snapshot.data()?['task_manager_items'];
    return [
      if (raw is List)
        for (final item in raw) ?TaskManagerItem.fromMap(item),
    ];
  }

  static Future<List<TaskManagerHistory>> loadAllHistory() async {
    DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await _projects.get(const GetOptions(source: Source.server));
    } on Object {
      snapshot = await _projects.get(const GetOptions(source: Source.cache));
    }
    final raw = snapshot.data()?['task_manager_history'];
    return [
      if (raw is List)
        for (final item in raw) ?TaskManagerHistory.fromMap(item),
    ];
  }

  static Future<List<TaskManagerItem>> loadFor(ProjectTask task) async {
    DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await _projects.get(const GetOptions(source: Source.server));
    } on Object {
      snapshot = await _projects.get(const GetOptions(source: Source.cache));
    }
    final raw = snapshot.data()?['task_manager_items'];
    final items = [
      if (raw is List)
        for (final item in raw)
          if (TaskManagerItem.fromMap(item) case final entry?)
            if (entry.belongsTo(task)) entry,
    ];
    items.sort((a, b) {
      final left = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final right = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return left.compareTo(right);
    });
    return items;
  }

  static Future<List<TaskManagerColumnTags>> loadColumnTagEntries(
    ProjectTask task,
  ) async {
    DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await _projects.get(const GetOptions(source: Source.server));
    } on Object {
      snapshot = await _projects.get(const GetOptions(source: Source.cache));
    }
    final raw = snapshot.data()?['task_manager_column_tags'];
    final result = <TaskManagerColumnTags>[];
    if (raw is List) {
      for (final item in raw) {
        final entry = TaskManagerColumnTags.fromMap(item);
        if (entry != null && entry.belongsTo(task)) {
          result.add(entry);
        }
      }
    }
    return result;
  }

  static Future<Map<TaskManagerStage, List<ProjectTeamMember>>> loadColumnTags(
    ProjectTask task,
  ) async {
    final entries = await loadColumnTagEntries(task);
    return {for (final entry in entries) entry.stage: entry.people};
  }

  static Future<void> saveColumnTags(TaskManagerColumnTags tags) async {
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_projects);
      final raw = snapshot.data()?['task_manager_column_tags'];
      final entries = <Map<String, Object?>>[];
      if (raw is List) {
        for (final item in raw) {
          if (item is! Map) continue;
          final current = TaskManagerColumnTags.fromMap(item);
          final same =
              current != null &&
              current.stage == tags.stage &&
              current.projectTaskId == tags.projectTaskId &&
              current.projectTask == tags.projectTask &&
              current.project == tags.project;
          if (same) continue;
          entries.add(Map<String, Object?>.from(item));
        }
      }
      entries.add(tags.toMap());
      transaction.set(_projects, {
        'task_manager_column_tags': entries,
      }, SetOptions(merge: true));
    });
  }

  static Future<void> add(
    TaskManagerItem item, {
    TaskManagerHistory? history,
  }) async {
    await _projects.set({
      'task_manager_items': FieldValue.arrayUnion([item.toMap()]),
      if (history != null)
        'task_manager_history': FieldValue.arrayUnion([history.toMap()]),
    }, SetOptions(merge: true));
  }

  /// Loads history for [task], including tasks and notes added before
  /// history was recorded.
  static Future<List<TaskManagerHistory>> loadHistory(ProjectTask task) async {
    DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await _projects.get(const GetOptions(source: Source.server));
    } on Object {
      snapshot = await _projects.get(const GetOptions(source: Source.cache));
    }
    final data = snapshot.data() ?? const <String, dynamic>{};
    final raw = data['task_manager_history'];
    final history = [
      if (raw is List)
        for (final entry in raw)
          if (TaskManagerHistory.fromMap(entry) case final value?)
            if (value.belongsTo(task)) value,
    ];

    final items = [
      if (data['task_manager_items'] is List)
        for (final entry in data['task_manager_items'] as List)
          if (TaskManagerItem.fromMap(entry) case final item?)
            if (item.belongsTo(task)) item,
    ];
    for (final item in items) {
      final recordedAdd = history.any(
        (entry) =>
            entry.action == 'added' &&
            (item.id.isNotEmpty
                ? entry.id == 'added-${item.id}'
                : entry.taskTitle == item.title),
      );
      if (!recordedAdd) {
        history.add(
          TaskManagerHistory(
            id: 'added-${item.id}',
            projectTaskId: item.projectTaskId,
            projectTask: item.projectTask,
            project: item.project,
            action: 'added',
            taskTitle: item.title,
            actorId: item.createdById,
            actorName: item.createdByName,
            toStage: item.columns.first,
            createdAt: item.createdAt,
          ),
        );
      }
      for (final note in item.notes) {
        final noteKey = 'note-${item.id}-${note.id}';
        if (history.any((entry) => entry.id == noteKey)) continue;
        final files = [for (final file in note.files) file.name].join(', ');
        history.add(
          TaskManagerHistory(
            id: noteKey,
            projectTaskId: item.projectTaskId,
            projectTask: item.projectTask,
            project: item.project,
            action: 'note',
            taskTitle: item.title,
            actorId: note.authorId,
            actorName: note.authorName,
            detail: [
              if (note.text.isNotEmpty) note.text,
              if (files.isNotEmpty) 'Attached: $files',
            ].join('\n'),
            createdAt: note.createdAt,
          ),
        );
      }
    }
    history.sort((a, b) {
      final left = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final right = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return right.compareTo(left);
    });
    return history;
  }

  /// Adds [note] to one task and returns that task's saved notes.
  static Future<List<TaskManagerNote>> addNote(
    TaskManagerItem item,
    TaskManagerNote note, {
    TaskManagerHistory? history,
  }) async {
    var saved = <TaskManagerNote>[...item.notes, note];
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_projects);
      final raw = snapshot.data()?['task_manager_items'];
      if (raw is! List) return;
      final items = <Map<String, Object?>>[];
      for (final entry in raw) {
        if (entry is! Map) continue;
        final current = TaskManagerItem.fromMap(entry);
        final same =
            current != null &&
            (item.id.isNotEmpty
                ? current.id == item.id
                : current.id.isEmpty &&
                      current.title == item.title &&
                      current.createdAt == item.createdAt);
        if (same) {
          saved = [...current.notes, note];
          items.add({
            ...Map<String, Object?>.from(entry),
            'notes': [for (final value in saved) value.toMap()],
          });
        } else {
          items.add(Map<String, Object?>.from(entry));
        }
      }
      transaction.set(_projects, {
        'task_manager_items': items,
        if (history != null)
          'task_manager_history': FieldValue.arrayUnion([history.toMap()]),
      }, SetOptions(merge: true));
    });
    return saved;
  }

  /// Saves edited fields of one task and keeps notes added in the meantime.
  static Future<void> updateItem(
    TaskManagerItem item, {
    TaskManagerHistory? history,
  }) async {
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_projects);
      final raw = snapshot.data()?['task_manager_items'];
      if (raw is! List) return;
      final items = <Map<String, Object?>>[];
      for (final entry in raw) {
        if (entry is! Map) continue;
        final current = TaskManagerItem.fromMap(entry);
        final same =
            current != null &&
            (item.id.isNotEmpty
                ? current.id == item.id
                : current.id.isEmpty &&
                      current.title == item.title &&
                      current.createdAt == item.createdAt);
        if (same) {
          items.add({
            ...Map<String, Object?>.from(entry),
            ...item.copyWith(notes: current.notes).toMap(),
          });
        } else {
          items.add(Map<String, Object?>.from(entry));
        }
      }
      transaction.set(_projects, {
        'task_manager_items': items,
        if (history != null)
          'task_manager_history': FieldValue.arrayUnion([history.toMap()]),
      }, SetOptions(merge: true));
    });
  }

  /// Removes one board task and keeps its history, including [history].
  static Future<void> removeItem(
    TaskManagerItem item, {
    TaskManagerHistory? history,
  }) async {
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_projects);
      final data = snapshot.data() ?? const <String, dynamic>{};

      bool sameItem(Map entry) {
        final current = TaskManagerItem.fromMap(entry);
        if (current == null) return false;
        if (item.id.isNotEmpty) return current.id == item.id;
        return current.id.isEmpty &&
            current.title == item.title &&
            current.createdAt == item.createdAt;
      }

      List<Map<String, Object?>> kept(Object? raw, bool Function(Map) drop) {
        return [
          if (raw is List)
            for (final entry in raw)
              if (entry is Map && !drop(entry))
                Map<String, Object?>.from(entry),
        ];
      }

      transaction.set(_projects, {
        'task_manager_items': kept(data['task_manager_items'], sameItem),
        if (history != null)
          'task_manager_history': FieldValue.arrayUnion([history.toMap()]),
      }, SetOptions(merge: true));
    });
  }

  static Future<void> updateStage(
    TaskManagerItem item,
    TaskManagerStage stage, {
    TaskManagerHistory? history,
  }) async {
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_projects);
      final raw = snapshot.data()?['task_manager_items'];
      if (raw is! List) return;
      final items = <Map<String, Object?>>[];
      for (final entry in raw) {
        if (entry is! Map) continue;
        final current = TaskManagerItem.fromMap(entry);
        final same =
            current != null &&
            (item.id.isNotEmpty
                ? current.id == item.id
                : current.id.isEmpty &&
                      current.title == item.title &&
                      current.createdAt == item.createdAt);
        if (same) {
          final movedDepartments = item.departments.isEmpty
              ? item.departments
              : TaskManagerItem.departmentStages.contains(stage)
              ? [stage]
              : item.departments;
          items.add(
            item
                .copyWith(
                  stage: stage,
                  departments: movedDepartments,
                  notes: current.notes,
                )
                .toMap(),
          );
        } else {
          items.add(Map<String, Object?>.from(entry));
        }
      }
      transaction.set(_projects, {
        'task_manager_items': items,
        if (history != null)
          'task_manager_history': FieldValue.arrayUnion([history.toMap()]),
      }, SetOptions(merge: true));
    });
  }
}
