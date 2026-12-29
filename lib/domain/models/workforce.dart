import '../../app_const.dart';

enum StudioTab {
  floor,
  tasks,
  projects,
  time,
  you,
  chat,
  rating,
  activity,
  ai,
  tools,
}

enum TaskFilter { all, open, done, previous, upcoming }

enum LeaveReason { sick, shoot, off }

enum TaskPriority { high, normal, low }

/// Columns on the task board, in the order they are shown.
enum TaskStatus { open, inProgress, testing, product, done }

String taskStatusLabel(TaskStatus status) {
  return switch (status) {
    TaskStatus.open => 'Open',
    TaskStatus.inProgress => 'In Progress',
    TaskStatus.testing => 'Testing',
    TaskStatus.product => 'Product',
    TaskStatus.done => 'Done',
  };
}

/// Reads a saved status. Older tasks only stored whether they were done.
TaskStatus taskStatusOf(Object? raw, {required bool done}) {
  if (done) return TaskStatus.done;
  final value = raw?.toString().trim() ?? '';
  for (final status in TaskStatus.values) {
    if (status.name == value && status != TaskStatus.done) return status;
  }
  return TaskStatus.open;
}

String leaveLabel(LeaveReason reason) {
  return switch (reason) {
    LeaveReason.sick => 'Sick',
    LeaveReason.shoot => 'Shoot',
    LeaveReason.off => 'Off',
  };
}

String priorityLabel(TaskPriority priority) {
  return switch (priority) {
    TaskPriority.high => 'High',
    TaskPriority.normal => 'Normal',
    TaskPriority.low => 'Low',
  };
}

class Employee({
  required final String name,
  required final String role,
  required final String team,
  required final String code,
  required final String email,
  required final String phone,
  required final String studio,
}) {
  String get firstName => name.split(' ').first;
}

class const TaskComment({
  required final String author,
  required final String body,
}) {}

class DayNote({
  required final String id,
  required final DateTime date,
  required final String body,
}) {}

class WorkTask({
  required final String id,
  required final String title,
  required final String detail,
  required final String lane,
  required final String assignee,
  required final String timeLabel,
  required final TaskPriority priority,
  required final bool today,
  required final bool done,
  final List<TaskComment> comments = const [],
  final String? pendingReason,
  final DateTime? onDate,
  final DateTime? createdOn,
  final String? assignedBy,

  /// Employee id of whoever assigned this, so they can follow it.
  final String? assignedById,
  final String? project,
  final TaskStatus status = TaskStatus.open,

  /// When the task was moved to Done, so it can stay in that column today.
  final DateTime? completedOn,
}) {
  /// The board column for this task. A closed task is always in Done.
  TaskStatus get boardStatus => done
      ? TaskStatus.done
      : status == TaskStatus.done
      ? TaskStatus.open
      : status;

  WorkTask copyWith({
    String? title,
    String? timeLabel,
    TaskPriority? priority,
    bool? today,
    bool? done,
    TaskStatus? status,
    String? assignee,
    List<TaskComment>? comments,
    String? pendingReason,
    DateTime? onDate,
    String? project,
    bool clearPending = false,
    bool clearProject = false,
    bool clearOnDate = false,
    bool clearAssignedBy = false,
  }) {
    final nextStatus =
        status ??
        (done == null
            ? this.status
            : done
            ? TaskStatus.done
            : this.status == TaskStatus.done
            ? TaskStatus.open
            : this.status);
    final nextDone = status != null
        ? status == TaskStatus.done
        : done ?? this.done;
    final DateTime? nextCompletedOn;
    if (!nextDone) {
      nextCompletedOn = null;
    } else if (!this.done) {
      nextCompletedOn = DateTime.now();
    } else {
      nextCompletedOn = completedOn;
    }
    return WorkTask(
      id: id,
      title: title ?? this.title,
      detail: detail,
      lane: lane,
      assignee: assignee ?? this.assignee,
      timeLabel: timeLabel ?? this.timeLabel,
      priority: priority ?? this.priority,
      today: today ?? this.today,
      done: nextDone,
      status: nextDone
          ? TaskStatus.done
          : nextStatus == TaskStatus.done
          ? TaskStatus.open
          : nextStatus,
      comments: comments ?? this.comments,
      pendingReason: clearPending ? null : pendingReason ?? this.pendingReason,
      onDate: clearOnDate ? null : onDate ?? this.onDate,
      createdOn: createdOn,
      assignedBy: clearAssignedBy ? null : assignedBy,
      assignedById: clearAssignedBy ? null : assignedById,
      project: clearProject ? null : project ?? this.project,
      completedOn: nextCompletedOn,
    );
  }
}

/// What the user should read for [assignedBy].
/// Admin assignments are stored as `admin` and team lead ones as `team lead`.
/// Anything else is the name of the client servicing member who assigned it.
String? assignedByLine(String? assignedBy) {
  final name = assignedBy?.trim() ?? '';
  final value = name.toLowerCase();
  if (value.isEmpty) return null;
  if (value == 'admin') return 'Assigned by admin';
  if (value == 'team lead') return 'Assigned by Team Lead';
  return 'Assigned by $name';
}

class CorrectionRequest({
  required final String id,
  required final String personId,
  required final String personName,
  required final DateTime claimedOut,
  required final String note,
  required final bool approved,
}) {}

class Shift({
  required final DateTime start,
  final DateTime? end,
  final bool missedOut = false,
  final String note = '',
}) {
  Duration elapsedAt(DateTime now) {
    final stop = end ?? now;
    if (!stop.isAfter(start)) return Duration.zero;
    return stop.difference(start);
  }

  Shift close(DateTime at) =>
      Shift(start: start, end: at, missedOut: missedOut, note: note);

  Shift copy() =>
      Shift(start: start, end: end, missedOut: missedOut, note: note);
}

/// Office close is 7:00 PM on the punch-in day.
DateTime officeClose(DateTime punchIn) {
  return DateTime(punchIn.year, punchIn.month, punchIn.day, 19);
}

class DayLog({
  required final DateTime date,
  required final List<Shift> shifts,
  required final bool isToday,
  required final bool upcoming,
}) {
  bool get logged => shifts.isNotEmpty;

  bool get missedOut => shifts.any((shift) => shift.missedOut);

  Duration workedAt(DateTime now) {
    var total = Duration.zero;
    for (final shift in shifts) {
      total += shift.elapsedAt(now);
    }
    return total;
  }
}

class DayRecord({
  required final DateTime date,
  required final DateTime? firstIn,
  required final DateTime? lastOut,
  required final Duration worked,
  required final bool isToday,
  required final bool upcoming,
}) {
  bool get logged => firstIn != null;

  bool get late {
    final start = firstIn;
    if (start == null) return false;
    return AppConst.arrivedLate(start);
  }

  bool get overtime => worked > const Duration(hours: 8);
}

bool arrivedLate(DateTime start) => AppConst.arrivedLate(start);

class const FloorMate({
  required final String name,
  required final String role,
  required final bool inStudio,
  required final bool onLeave,
  required final bool late,
  final LeaveReason? leaveReason,
  final String? note,
});

class FloorStatus({
  required final String id,
  required final String name,
  required final String role,
  required final bool inStudio,
  required final bool onLeave,
  required final bool late,
  required final DateTime? punchedInAt,
  required final DateTime? lastOut,
  required final Duration worked,
  final LeaveReason? leaveReason,
  final String? note,
});
