import 'package:cloud_firestore/cloud_firestore.dart';

import '../notifications/task_chat_link.dart';
import 'project_directory.dart';
import 'project_task_directory.dart';
import 'task_manager_directory.dart';

String _id(String value) => value.trim().toUpperCase();

/// The name shown after `@`.
String mentionName(ProjectTeamMember person) =>
    person.name.trim().isEmpty ? person.id.trim() : person.name.trim();

/// One message in the chat of a task manager.
class TaskChatMessage {
  const TaskChatMessage({
    required this.note,
    this.mentions = const [],
    this.fromTask = '',
  });

  final TaskManagerNote note;
  final List<ProjectTeamMember> mentions;

  /// The card an older note was written on.
  final String fromTask;

  static TaskChatMessage? fromMap(Object? raw) {
    final note = TaskManagerNote.fromMap(raw);
    if (note == null || raw is! Map) return null;
    return TaskChatMessage(
      note: note,
      mentions: [
        if (raw['mentions'] is List)
          for (final person in raw['mentions'] as List)
            ?ProjectTeamMember.fromMap(person),
      ],
    );
  }
}

/// Where `@Full Name` appears in a message.
typedef MentionSpan = ({int start, int end, ProjectTeamMember person});

/// Finds `@Full Name` for each of [people] in [text], in reading order.
List<MentionSpan> findMentions(String text, List<ProjectTeamMember> people) {
  if (!text.contains('@') || people.isEmpty) return const [];
  final byName = <String, ProjectTeamMember>{};
  for (final person in people) {
    final name = mentionName(person).toLowerCase();
    if (name.isNotEmpty) byName.putIfAbsent(name, () => person);
  }
  if (byName.isEmpty) return const [];
  final names = byName.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  final pattern = RegExp(
    '(?<![\\w@.])@(${names.map(RegExp.escape).join('|')})(?![\\w])',
    caseSensitive: false,
  );
  return [
    for (final match in pattern.allMatches(text))
      if (byName[match.group(1)!.toLowerCase()] case final person?)
        (start: match.start, end: match.end, person: person),
  ];
}

/// Everyone mentioned in [text], once each.
List<ProjectTeamMember> mentionedPeople(
  String text,
  List<ProjectTeamMember> people,
) {
  final seen = <String>{};
  return [
    for (final span in findMentions(text, people))
      if (seen.add(_id(span.person.id))) span.person,
  ];
}

/// People added to this task manager who can be mentioned.
List<ProjectTeamMember> taskChatPeople({
  required ProjectRecord project,
  required ProjectTask task,
  List<TaskManagerColumnTags> columns = const [],
  List<TaskManagerItem> items = const [],
  List<ProjectTeamMember> teamPeople = const [],
  String except = '',
}) {
  final handler = project.handledById.trim();
  final removed = {
    for (final column in columns)
      if (_id(column.removedHandlerId) == _id(handler)) column.stage,
  };
  final handlerAdded =
      handler.isNotEmpty &&
      !(removed.contains(TaskManagerStage.clientServicing) &&
          removed.contains(TaskManagerStage.finalReview));
  final seen = <String>{'', _id(except)};
  return [
    for (final person in [
      ...task.members,
      if (task.members.isEmpty) ...teamPeople,
      if (handlerAdded)
        ProjectTeamMember(id: handler, name: project.handledByName.trim()),
      for (final column in columns) ...column.people,
      for (final item in items) ...item.tagged,
    ])
      if (seen.add(_id(person.id))) person,
  ]..sort(
    (a, b) =>
        mentionName(a).toLowerCase().compareTo(mentionName(b).toLowerCase()),
  );
}

/// Identifies the chat of one task manager.
String taskChatKey(ProjectTask task) {
  if (task.id.isNotEmpty) return task.id;
  final legacy =
      '${task.project.trim().toLowerCase()}|${task.heading.trim().toLowerCase()}';
  return 'legacy-${Uri.encodeComponent(legacy)}';
}

String taskChatLinkFor(ProjectTask task) => '$taskChatRef${taskChatKey(task)}';

/// The text of the notification sent to a mentioned person.
String taskChatNotice(ProjectTask task, TaskManagerNote note) {
  final actor = note.authorName.trim().isEmpty
      ? 'Someone'
      : note.authorName.trim();
  final body = note.text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final text = '$actor mentioned you in ${task.heading}: $body';
  // Push messages are cut at 180 characters.
  return text.length <= 170 ? text : '${text.substring(0, 169).trim()}…';
}

/// Older card notes and chat messages together, oldest first.
List<TaskChatMessage> mergeTaskChat(
  List<TaskManagerItem> items,
  List<TaskChatMessage> messages,
) {
  final epoch = DateTime.fromMillisecondsSinceEpoch(0);
  return [
    for (final item in items)
      for (final note in item.notes)
        TaskChatMessage(note: note, fromTask: item.title),
    ...messages,
  ]..sort(
    (a, b) => (a.note.createdAt ?? epoch).compareTo(b.note.createdAt ?? epoch),
  );
}

/// Messages from other people that arrived after [seen].
int unreadTaskChats(
  List<TaskChatMessage> messages, {
  required String me,
  DateTime? seen,
}) {
  return messages.where((message) {
    final at = message.note.createdAt;
    if (at == null || _id(message.note.authorId) == _id(me)) return false;
    return seen == null || at.isAfter(seen);
  }).length;
}

/// When the newest of [messages] was written.
DateTime? newestTaskChat(List<TaskChatMessage> messages) {
  DateTime? newest;
  for (final message in messages) {
    final at = message.note.createdAt;
    if (at != null && (newest == null || at.isAfter(newest))) newest = at;
  }
  return newest;
}

abstract class TaskChatStore {
  const TaskChatStore();

  /// The newest message [employeeId] has seen in this chat.
  Stream<DateTime?> watchSeen(ProjectTask task, String employeeId);

  Future<void> markSeen(ProjectTask task, String employeeId, DateTime at);

  Stream<List<TaskChatMessage>> watch(ProjectTask task);

  Future<void> send(ProjectTask task, TaskChatMessage message);
}

/// Each message is its own document in `task_chat`.
class TaskChatDirectory extends TaskChatStore {
  const TaskChatDirectory();

  static CollectionReference<Map<String, dynamic>> get _messages =>
      FirebaseFirestore.instance.collection('task_chat');

  static DocumentReference<Map<String, dynamic>> _seen(
    ProjectTask task,
    String employeeId,
  ) => FirebaseFirestore.instance
      .collection('task_chat_seen')
      .doc('${_id(employeeId)}_${taskChatKey(task)}');

  @override
  Stream<DateTime?> watchSeen(ProjectTask task, String employeeId) {
    return _seen(task, employeeId).snapshots().map(
      (snapshot) => DateTime.tryParse('${snapshot.data()?['seen_at']}'),
    );
  }

  @override
  Future<void> markSeen(ProjectTask task, String employeeId, DateTime at) {
    return _seen(task, employeeId).set({
      'employee_id': _id(employeeId),
      'chat': taskChatKey(task),
      'seen_at': at.toUtc().toIso8601String(),
    });
  }

  @override
  Stream<List<TaskChatMessage>> watch(ProjectTask task) {
    return _messages
        .where('chat', isEqualTo: taskChatKey(task))
        .snapshots()
        .map(
          (snapshot) => [
            for (final doc in snapshot.docs)
              ?TaskChatMessage.fromMap(doc.data()),
          ],
        );
  }

  Future<void> deleteChat(ProjectTask task) async {
    final chat = taskChatKey(task);
    final messages = await _messages.where('chat', isEqualTo: chat).get();
    for (final doc in messages.docs) {
      await doc.reference.delete();
    }
  }

  @override
  Future<void> send(ProjectTask task, TaskChatMessage message) {
    return _messages.doc(message.note.id).set({
      ...message.note.toMap(),
      'created_at': (message.note.createdAt ?? DateTime.now())
          .toUtc()
          .toIso8601String(),
      'chat': taskChatKey(task),
      'mentions': [for (final person in message.mentions) person.toMap()],
    });
  }
}
