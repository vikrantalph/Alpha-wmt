import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../domain/models/workforce.dart';
import '../../ui/core/format.dart';
import '../api/studio_api.dart';
import 'office_directory.dart';

class TaskDirectory {
  static final _tasks = FirebaseFirestore.instance.collection('task');

  /// Returns null when the read fails, so a refresh does not wipe local tasks.
  static Future<List<WorkTask>?> load(String employeeId) async {
    final id = employeeId.trim();
    if (id.isEmpty) return const [];
    final keys = {id, id.toUpperCase(), id.toLowerCase()}.toList();
    try {
      final snapshot = await _tasks.where('employee_id', whereIn: keys).get();
      final seen = <String>{};
      final tasks = <WorkTask>[];
      for (final doc in snapshot.docs) {
        final task = _taskOf(doc.data());
        if (task == null || !seen.add(task.id)) continue;
        tasks.add(task);
      }
      return tasks;
    } on Object catch (error, stack) {
      debugPrint('Tasks were not read: $error\n$stack');
      return null;
    }
  }

  /// Writes [tasks] for this employee. Other task documents stay in place,
  /// including closed and previous tasks.
  static Future<bool> uploadAll({
    required StaffAccount account,
    required List<WorkTask> tasks,
  }) async {
    if (account.employeeId.isEmpty) return false;
    if (tasks.isEmpty) return true;
    try {
      final batch = FirebaseFirestore.instance.batch();
      for (final task in tasks) {
        batch.set(
          _tasks.doc(_docId(account.employeeId, task.id)),
          _data(account.employeeId, task),
        );
      }
      await batch.commit();
      return true;
    } on Object catch (error, stack) {
      debugPrint('Tasks were not saved: $error\n$stack');
      return false;
    }
  }

  /// Removes one task document. Closing a task does not call this.
  static Future<void> deleteOne({
    required String employeeId,
    required String taskId,
  }) async {
    final id = employeeId.trim();
    final task = taskId.trim();
    if (id.isEmpty || task.isEmpty) return;
    try {
      final keys = {id, id.toUpperCase(), id.toLowerCase()};
      final batch = FirebaseFirestore.instance.batch();
      for (final key in keys) {
        batch.delete(_tasks.doc(_docId(key, task)));
      }
      await batch.commit();
    } on Object catch (error, stack) {
      debugPrint('Task was not removed: $error\n$stack');
    }
  }

  static String taskIdFor(int stamp) => 't$stamp';

  static String teamTaskIdFor(int stamp, int index) => 't${stamp}_$index';

  /// The people [addForTeam] writes for, in the order their ids are numbered.
  static List<OfficePerson> teamMembers(List<OfficePerson> people) => [
    for (final person in people)
      if (person.employeeId.trim().isNotEmpty) person,
  ];

  /// Tasks [assignerId] gave to other people, newest first.
  static Future<List<OfficeTask>?> assignedBy(String assignerId) async {
    final id = assignerId.trim().toUpperCase();
    if (id.isEmpty) return const [];
    try {
      final snap = await _tasks.where('assigned_by_id', isEqualTo: id).get();
      final items = <OfficeTask>[];
      for (final doc in snap.docs) {
        final data = doc.data();
        final task = _taskOf(data);
        final owner = data['employee_id']?.toString().trim() ?? '';
        if (task == null || owner.isEmpty) continue;
        if (owner.toUpperCase() == id) continue;
        items.add(OfficeTask(employeeId: owner, task: task));
      }
      items.sort((a, b) {
        final left = a.task.createdOn ?? DateTime.fromMillisecondsSinceEpoch(0);
        final right =
            b.task.createdOn ?? DateTime.fromMillisecondsSinceEpoch(0);
        return right.compareTo(left);
      });
      return items;
    } on Object catch (error, stack) {
      debugPrint('Assigned tasks were not read: $error\n$stack');
      return null;
    }
  }

  /// Adds one task for [employeeId] without changing their other tasks.
  static Future<bool> addFor({
    required String employeeId,
    required String assignee,
    required String title,
    required String timeLabel,
    required TaskPriority priority,
    String? assignedBy,
    String? assignedById,
    String? project,
    DateTime? onDate,
    int? stamp,
  }) async {
    final id = employeeId.trim();
    final name = assignee.trim();
    final text = title.trim();
    if (id.isEmpty || text.isEmpty) return false;
    try {
      final task = WorkTask(
        id: taskIdFor(stamp ?? DateTime.now().millisecondsSinceEpoch),
        title: text,
        detail: 'Assigned from the studio desk.',
        lane: '',
        assignee: name.isEmpty ? id : name,
        timeLabel: timeLabel,
        priority: priority,
        today: !_isLater(onDate),
        done: false,
        createdOn: DateTime.now(),
        assignedBy: _by(assignedBy),
        assignedById: _by(assignedBy) == null ? null : _by(assignedById),
        project: _by(project),
        onDate: _laterDay(onDate),
      );
      await _tasks.doc(_docId(id, task.id)).set(_data(id, task));
      return true;
    } on Object catch (error, stack) {
      debugPrint('Task was not assigned: $error\n$stack');
      return false;
    }
  }

  /// Gives the same task to each person on a team.
  static Future<bool> addForTeam({
    required List<OfficePerson> people,
    required String title,
    required String timeLabel,
    required TaskPriority priority,
    String? assignedBy,
    String? assignedById,
    String? project,
    DateTime? onDate,
    String? withoutAssignedById,
    int? stamp,
  }) async {
    final text = title.trim();
    final skip = withoutAssignedById?.trim().toUpperCase() ?? '';
    final members = teamMembers(people);
    if (text.isEmpty || members.isEmpty) return false;
    try {
      final batch = FirebaseFirestore.instance.batch();
      final at = stamp ?? DateTime.now().millisecondsSinceEpoch;
      final created = DateTime.now();
      for (var index = 0; index < members.length; index++) {
        final person = members[index];
        final name = person.name.trim();
        final own =
            skip.isNotEmpty && person.employeeId.trim().toUpperCase() == skip;
        final task = WorkTask(
          id: teamTaskIdFor(at, index),
          title: text,
          detail: 'Assigned from the studio desk.',
          lane: '',
          assignee: name.isEmpty ? person.employeeId : name,
          timeLabel: timeLabel,
          priority: priority,
          today: !_isLater(onDate),
          done: false,
          createdOn: created,
          assignedBy: own ? null : _by(assignedBy),
          assignedById: own ? null : _by(assignedById),
          project: _by(project),
          onDate: _laterDay(onDate),
        );
        batch.set(
          _tasks.doc(_docId(person.employeeId, task.id)),
          _data(person.employeeId, task),
        );
      }
      await batch.commit();
      return true;
    } on Object catch (error, stack) {
      debugPrint('Team task was not assigned: $error\n$stack');
      return false;
    }
  }

  /// Writes [task] for [employeeId]. Moves the document when the person changes.
  static Future<bool> updateFor({
    required String employeeId,
    required String previousEmployeeId,
    required WorkTask task,
  }) async {
    final id = employeeId.trim();
    final previous = previousEmployeeId.trim();
    if (id.isEmpty || task.id.isEmpty || task.title.trim().isEmpty) {
      return false;
    }
    try {
      await _tasks.doc(_docId(id, task.id)).set(_data(id, task));
      if (previous.isNotEmpty && previous != id) {
        await _tasks.doc(_docId(previous, task.id)).delete();
      }
      return true;
    } on Object catch (error, stack) {
      debugPrint('Task was not updated: $error\n$stack');
      return false;
    }
  }

  static bool _isLater(DateTime? day) {
    if (day == null) return false;
    return dateOnly(day).isAfter(dateOnly(DateTime.now()));
  }

  static DateTime? _laterDay(DateTime? day) =>
      _isLater(day) ? dateOnly(day!) : null;

  static String? _by(String? name) {
    final trimmed = name?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  static String _docId(String employeeId, String taskId) =>
      '${employeeId}_$taskId';

  static Map<String, Object?> _data(String employeeId, WorkTask task) {
    return {
      'employee_id': employeeId,
      'id': task.id,
      'title': task.title,
      'detail': task.detail,
      'lane': task.lane,
      'assignee': task.assignee,
      'time_label': task.timeLabel,
      'priority': task.priority.name,
      'today': task.today,
      'done': task.done,
      'status': task.boardStatus.name,
      if (task.done && task.completedOn != null)
        'completed_on': task.completedOn!.toIso8601String(),
      if (task.pendingReason != null) 'pending_reason': task.pendingReason,
      if (task.onDate != null) 'on_date': task.onDate!.toIso8601String(),
      if (task.createdOn != null)
        'created_on': task.createdOn!.toIso8601String(),
      if (task.assignedBy != null && task.assignedBy!.trim().isNotEmpty)
        'assigned_by': task.assignedBy!.trim(),
      if (task.assignedById != null && task.assignedById!.trim().isNotEmpty)
        'assigned_by_id': task.assignedById!.trim().toUpperCase(),
      if (task.project != null && task.project!.trim().isNotEmpty)
        'project': task.project!.trim(),
      'comments': [
        for (final comment in task.comments)
          {'author': comment.author, 'body': comment.body},
      ],
    };
  }

  static WorkTask? _taskOf(Map<String, dynamic> data) {
    final id = data['id']?.toString() ?? '';
    final title = data['title']?.toString() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    final comments = <TaskComment>[];
    final rawComments = data['comments'];
    if (rawComments is List) {
      for (final item in rawComments) {
        if (item is! Map) continue;
        comments.add(
          TaskComment(
            author: item['author']?.toString() ?? '',
            body: item['body']?.toString() ?? '',
          ),
        );
      }
    }
    final onDate = DateTime.tryParse('${data['on_date']}');
    final createdOn = DateTime.tryParse('${data['created_on']}');
    return WorkTask(
      id: id,
      title: title,
      detail: data['detail']?.toString() ?? '',
      lane: data['lane']?.toString() ?? '',
      assignee: data['assignee']?.toString() ?? '',
      timeLabel: data['time_label']?.toString() ?? '',
      priority: switch (data['priority']?.toString()) {
        'high' => TaskPriority.high,
        'low' => TaskPriority.low,
        _ => TaskPriority.normal,
      },
      today: data['today'] == true,
      done: data['done'] == true,
      status: taskStatusOf(data['status'], done: data['done'] == true),
      completedOn: DateTime.tryParse('${data['completed_on']}'),
      comments: comments,
      pendingReason: data['pending_reason']?.toString(),
      onDate: onDate,
      createdOn: createdOn,
      assignedBy: _by(data['assigned_by']?.toString()),
      assignedById: _by(data['assigned_by_id']?.toString())?.toUpperCase(),
      project: _by(data['project']?.toString()),
    );
  }
}
