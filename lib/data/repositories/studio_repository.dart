import '../../domain/models/workforce.dart';
import '../../ui/core/format.dart';
import '../api/studio_api.dart';

/// Signed-in account and punch times kept on this device.
class StudioRepository {
  StudioRepository({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  String _signedInId = '';
  StaffAccount? account;

  void applyAccount(
    StaffAccount value, {
    Map<DateTime, List<Shift>> days = const {},
  }) {
    account = value;
    _signedInId = value.employeeId;
    _loadLoggedDays(days);
    // A previous day stays open until the user punches out.
    // That punch out is stored in Firebase and is not sent to the studio.
    account = value.copyWith(punchedIn: _isOnFloor(_signedInId));
  }

  void rememberPunch(bool punchedIn) {
    final current = account;
    if (current == null) return;
    account = current.copyWith(punchedIn: punchedIn);
  }

  Employee get employee {
    final signedIn = account;
    if (signedIn == null) {
      return Employee(
        name: '',
        role: 'Staff',
        team: 'The Alpha Agency',
        code: '',
        email: '',
        phone: '',
        studio: '',
      );
    }
    return Employee(
      name: signedIn.name,
      role: signedIn.superuser ? 'Admin' : 'Staff',
      team: 'The Alpha Agency',
      code: signedIn.employeeId,
      email: signedIn.email,
      phone: signedIn.mobile,
      studio: 'C-806, Nirvana Courtyard, Sec 50, Gurgaon',
    );
  }

  final List<WorkTask> _tasks = [];

  final Map<String, List<Shift>> _today = {};
  final Map<DateTime, List<Shift>> _loggedDays = {};
  final Set<String> _onLeave = {};
  final Map<String, LeaveReason> _leaveReason = {};
  final Map<String, String> _notes = {};
  final List<CorrectionRequest> _corrections = [];
  final List<DayNote> _dayNotes = [];
  int _sequence = 20;

  DateTime get now => _clock();

  List<WorkTask> get tasks => List.unmodifiable(_tasks);

  List<CorrectionRequest> get corrections => List.unmodifiable(_corrections);

  bool get isOnFloor => _isOnFloor(_signedInId);

  DateTime? get punchedInAt => _punchedInAt(_signedInId);

  List<Shift> shiftsToday(DateTime now) => _shiftsOn(dateOnly(now), now);

  List<Shift> shiftsOn(DateTime date) => _shiftsOn(dateOnly(date), _clock());

  /// True when every punch on [date] is already closed.
  bool punchedOutOn(DateTime date) {
    final shifts = _shiftsOn(dateOnly(date), _clock());
    if (shifts.isEmpty) return false;
    return shifts.every((shift) => shift.end != null);
  }

  Duration workedToday(DateTime now) => _worked(_signedInId, now);

  List<FloorStatus> roster(DateTime now) {
    final signedIn = account;
    if (signedIn == null || _signedInId.isEmpty) return const [];
    return [
      FloorStatus(
        id: _signedInId,
        name: signedIn.name,
        role: signedIn.superuser ? 'Admin' : 'Staff',
        inStudio: _isOnFloor(_signedInId) && !_onLeave.contains(_signedInId),
        onLeave: _onLeave.contains(_signedInId),
        late: _isLate(_signedInId),
        punchedInAt: _punchedInAt(_signedInId),
        lastOut: _lastOut(_signedInId),
        worked: _worked(_signedInId, now),
        leaveReason: _leaveReason[_signedInId],
        note: _notes[_signedInId],
      ),
    ];
  }

  List<FloorMate> floorMates(DateTime now) {
    return [
      for (final person in roster(now))
        FloorMate(
          name: person.name,
          role: person.role,
          inStudio: person.inStudio,
          onLeave: person.onLeave,
          late: person.late,
          leaveReason: person.leaveReason,
          note: person.note,
        ),
    ];
  }

  List<DayLog> weekLog(DateTime now) {
    final today = dateOnly(now);
    final monday = today.subtract(Duration(days: today.weekday - 1));
    return List.generate(5, (index) {
      final date = monday.add(Duration(days: index));
      if (date.isAfter(today)) {
        return DayLog(
          date: date,
          shifts: const [],
          isToday: false,
          upcoming: true,
        );
      }
      return DayLog(
        date: date,
        shifts: _shiftsOn(date, now),
        isToday: isSameDay(date, today),
        upcoming: false,
      );
    });
  }

  Map<DateTime, List<Shift>> loggedDays() {
    return {
      for (final entry in _loggedDays.entries)
        entry.key: [for (final shift in entry.value) shift.copy()],
    };
  }

  List<DayRecord> week(DateTime now) {
    return [
      for (final day in weekLog(now))
        DayRecord(
          date: day.date,
          firstIn: day.shifts.isEmpty ? null : day.shifts.first.start,
          lastOut: day.shifts.isEmpty ? null : day.shifts.last.end,
          worked: day.workedAt(now),
          isToday: day.isToday,
          upcoming: day.upcoming,
        ),
    ];
  }

  Duration workedThisWeek(DateTime now) {
    return week(now).fold(Duration.zero, (sum, day) => sum + day.worked);
  }

  List<DayRecord> month(DateTime now) {
    final today = dateOnly(now);
    final start = DateTime(today.year, today.month, 1);
    final last = DateTime(today.year, today.month + 1, 0);
    final days = <DayRecord>[];
    for (
      var date = start;
      !date.isAfter(last);
      date = date.add(const Duration(days: 1))
    ) {
      if (date.weekday > DateTime.friday) continue;
      if (isSameDay(date, today)) {
        final shifts = _today[_signedInId] ?? const <Shift>[];
        final open = isOnFloor;
        days.add(
          DayRecord(
            date: date,
            firstIn: shifts.isEmpty ? null : shifts.first.start,
            lastOut: open || shifts.isEmpty ? null : shifts.last.end,
            worked: workedToday(now),
            isToday: true,
            upcoming: false,
          ),
        );
        continue;
      }
      if (date.isAfter(today)) {
        days.add(
          DayRecord(
            date: date,
            firstIn: null,
            lastOut: null,
            worked: Duration.zero,
            isToday: false,
            upcoming: true,
          ),
        );
        continue;
      }
      days.add(_loggedRecord(date));
    }
    return days;
  }

  Duration workedThisMonth(DateTime now) {
    return month(now).fold(Duration.zero, (sum, day) => sum + day.worked);
  }

  void punchIn(DateTime at) {
    punchInPerson(_signedInId, at);
    _mirrorLogged();
  }

  void punchOut(DateTime at, {String? note}) {
    punchOutPerson(_signedInId, at, note: note);
    _mirrorLogged();
  }

  /// An open punch from before today. Same-day punches stay on the dial.
  Shift? pendingPunchOut() {
    final today = dateOnly(_clock());
    final dates = _loggedDays.keys.toList()..sort();
    for (final date in dates.reversed) {
      if (!date.isBefore(today)) continue;
      final shifts = _loggedDays[date]!;
      for (final shift in shifts.reversed) {
        if (shift.end == null) return shift;
      }
    }
    final live = _today[_signedInId];
    if (live == null) return null;
    for (final shift in live.reversed) {
      if (shift.end == null && dateOnly(shift.start).isBefore(today)) {
        return shift;
      }
    }
    return null;
  }

  /// Keeps [start] open so a forgotten punch out can be saved later.
  void ensurePendingPunch(DateTime start) {
    final day = dateOnly(start);
    final logged = _loggedDays.putIfAbsent(day, () => []);
    final known = logged.any(
      (shift) => shift.start.difference(start).inMinutes.abs() <= 2,
    );
    if (known) {
      final stillOpen = logged.any(
        (shift) =>
            shift.end == null &&
            shift.start.difference(start).inMinutes.abs() <= 2,
      );
      if (!stillOpen) return;
    } else {
      logged.add(Shift(start: start));
    }
    final live = _today.putIfAbsent(_signedInId, () => []);
    final shown = live.any(
      (shift) =>
          shift.end == null &&
          shift.start.difference(start).inMinutes.abs() <= 2,
    );
    if (!shown) live.add(Shift(start: start));
  }

  /// Closes the forgotten punch at [at] without treating it as a same-day punch out.
  void punchOutMissed(DateTime at) {
    final day = dateOnly(at);
    final logged = _loggedDays[day];
    if (logged != null) {
      final index = logged.lastIndexWhere((item) => item.end == null);
      if (index >= 0) {
        final open = logged[index];
        logged[index] = Shift(
          start: open.start,
          end: at,
          missedOut: true,
          note: open.note,
        );
      }
    }
    final live = _today[_signedInId];
    if (live != null) {
      final index = live.lastIndexWhere(
        (item) => item.end == null && isSameDay(item.start, day),
      );
      if (index >= 0) {
        final open = live[index];
        live[index] = Shift(
          start: open.start,
          end: at,
          missedOut: true,
          note: open.note,
        );
      }
      final stillOpen = live.indexWhere((item) => item.end == null);
      if (stillOpen >= 0 && live.last.end != null) {
        live.add(live.removeAt(stillOpen));
      }
    }
    _mirrorLogged();
  }

  /// Writes the pending reason and, when asked, a copy of each open task for tomorrow.
  void carryOpenTasks({String? pendingReason, bool moveNextDay = false}) {
    final why = pendingReason?.trim();
    final hasWhy = why != null && why.isNotEmpty;
    if (!hasWhy && !moveNextDay) return;
    final tomorrow = dateOnly(_clock()).add(const Duration(days: 1));
    final carry = <WorkTask>[];
    for (var index = 0; index < _tasks.length; index++) {
      final task = _tasks[index];
      if (!_leftToday(task)) continue;
      if (hasWhy) _tasks[index] = task.copyWith(pendingReason: why);
      if (moveNextDay) carry.add(_tasks[index]);
    }
    for (final task in carry) {
      final copy = _nextDayCopy(task, tomorrow);
      if (_tasks.any((item) => item.id == copy.id)) continue;
      _tasks.insert(0, copy);
    }
  }

  void clearLocalPunches() {
    _loggedDays.clear();
    _today.remove(_signedInId);
    account = null;
  }

  void punchInPerson(String id, DateTime at) {
    if (_onLeave.contains(id) || _isOnFloor(id)) return;
    _notes.remove(id);
    _today.putIfAbsent(id, () => []).add(Shift(start: at));
  }

  void setLeave(String id, {LeaveReason? reason}) {
    if (reason != null) {
      _onLeave.add(id);
      _leaveReason[id] = reason;
      if (_isOnFloor(id)) {
        punchOutPerson(id, _clock(), note: leaveLabel(reason));
      }
      return;
    }
    _onLeave.remove(id);
    _leaveReason.remove(id);
  }

  void punchOutPerson(String id, DateTime at, {String? note}) {
    if (!_isOnFloor(id)) return;
    final shifts = _today[id]!;
    final last = shifts.removeLast();
    shifts.add(last.close(at));
    final trimmed = note?.trim();
    if (trimmed != null && trimmed.isNotEmpty) _notes[id] = trimmed;
  }

  bool _leftToday(WorkTask task) {
    if (task.done) return false;
    final now = _clock();
    final planned = task.onDate;
    if (planned != null) return isSameDay(planned, now);
    if (task.today) return true;
    final created = task.createdOn;
    if (created == null) return false;
    return isSameDay(created, now);
  }

  WorkTask _nextDayCopy(WorkTask task, DateTime day) {
    _sequence += 1;
    return WorkTask(
      id: 'next_${day.millisecondsSinceEpoch}_${task.id}',
      title: task.title,
      detail: task.detail,
      lane: task.lane,
      assignee: task.assignee,
      timeLabel: _dueLabel(day),
      priority: task.priority,
      today: false,
      done: false,
      status: task.boardStatus == TaskStatus.done
          ? TaskStatus.open
          : task.boardStatus,
      onDate: day,
      createdOn: day,
      assignedBy: task.assignedBy,
      assignedById: task.assignedById,
      project: task.project,
    );
  }

  void replaceTasks(List<WorkTask> tasks) {
    _tasks
      ..clear()
      ..addAll(tasks);
    for (final task in tasks) {
      final number = int.tryParse(task.id.replaceFirst(RegExp(r'^t'), ''));
      if (number != null && number > _sequence) _sequence = number;
    }
  }

  void setTaskStatus(String id, TaskStatus status) {
    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    _tasks[index] = _tasks[index].copyWith(
      status: status,
      clearPending: status == TaskStatus.done,
    );
  }

  void setTaskDone(String id, {required bool done}) {
    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    _tasks[index] = _tasks[index].copyWith(done: done, clearPending: done);
  }

  void toggleTask(String id) {
    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    final task = _tasks[index];
    final done = !task.done;
    _tasks[index] = task.copyWith(done: done, clearPending: done);
  }

  void removeTask(String id) {
    _tasks.removeWhere((task) => task.id == id);
  }

  void addTask({
    required String title,
    required String lane,
    required String assignee,
    TaskPriority priority = TaskPriority.normal,
    String dueLabel = 'Today · 17:00',
    DateTime? onDate,
    String? project,
  }) {
    _sequence += 1;
    final day = onDate == null ? null : dateOnly(onDate);
    _tasks.insert(
      0,
      WorkTask(
        id: 't$_sequence',
        title: title,
        detail: day == null
            ? 'Assigned from the studio desk.'
            : 'Planned on the month calendar.',
        lane: lane,
        assignee: assignee,
        timeLabel: dueLabel,
        priority: priority,
        today: day == null
            ? !dueLabel.startsWith('Tomorrow')
            : isSameDay(day, dateOnly(_clock())),
        done: false,
        onDate: day,
        createdOn: _clock(),
        project: _projectOrNull(project),
      ),
    );
  }

  List<DayNote> notesOn(DateTime date) {
    return _dayNotes.where((note) => isSameDay(note.date, date)).toList();
  }

  List<WorkTask> tasksOn(DateTime date) {
    return _tasks.where((task) {
      final day = _taskDay(task);
      return day != null && isSameDay(day, date);
    }).toList();
  }

  void addDayNote(DateTime date, String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return;
    _sequence += 1;
    _dayNotes.insert(
      0,
      DayNote(id: 'n$_sequence', date: dateOnly(date), body: trimmed),
    );
  }

  void removeDayNote(String id) {
    _dayNotes.removeWhere((note) => note.id == id);
  }

  DateTime? _taskDay(WorkTask task) {
    final planned = task.onDate;
    if (planned != null) return dateOnly(planned);
    final today = dateOnly(_clock());
    if (task.today) return today;
    if (task.timeLabel.startsWith('Tomorrow')) {
      return today.add(const Duration(days: 1));
    }
    return null;
  }

  /// A task planned for today becomes a today task when that day arrives.
  int promotePlannedTasks(DateTime now) {
    final today = dateOnly(now);
    var changed = 0;
    for (var index = 0; index < _tasks.length; index++) {
      final task = _tasks[index];
      final planned = task.onDate;
      if (planned == null || !isSameDay(planned, today)) continue;
      final label = _todayLabel(task.timeLabel);
      if (task.today && label == task.timeLabel) continue;
      _tasks[index] = task.copyWith(today: true, timeLabel: label);
      changed += 1;
    }
    return changed;
  }

  String _todayLabel(String label) {
    final lower = label.toLowerCase();
    if (lower.startsWith('about ') || lower.startsWith('today')) return label;
    return 'Today';
  }

  String _dueLabel(DateTime date) {
    final today = dateOnly(_clock());
    final tomorrow = today.add(const Duration(days: 1));
    if (isSameDay(date, today)) return 'Today · 17:00';
    if (isSameDay(date, tomorrow)) return 'Tomorrow · 17:00';
    return '${date.day} ${monthShort(date)} · 17:00';
  }

  void updateTask({
    required String id,
    required String title,
    required TaskPriority priority,
    required String timeLabel,
    String? project,
    bool clearProject = false,
    DateTime? onDate,
    bool clearOnDate = false,
  }) {
    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    final task = _tasks[index];
    final day = clearOnDate || onDate == null ? null : dateOnly(onDate);
    final later = day != null && !isSameDay(day, dateOnly(_clock()));
    _tasks[index] = task.copyWith(
      title: trimmed,
      priority: priority,
      timeLabel: timeLabel,
      today: !later,
      project: project,
      clearProject: clearProject,
      onDate: later ? day : null,
      clearOnDate: !later,
    );
  }

  String? _projectOrNull(String? project) {
    final name = project?.trim() ?? '';
    return name.isEmpty ? null : name;
  }

  void reassignTask(String id, String assignee) {
    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    _tasks[index] = _tasks[index].copyWith(assignee: assignee);
  }

  void addComment(String id, {required String author, required String body}) {
    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    final task = _tasks[index];
    _tasks[index] = task.copyWith(
      comments: [
        ...task.comments,
        TaskComment(author: author, body: body.trim()),
      ],
    );
  }

  void requestCorrection({required DateTime claimedOut, required String note}) {
    _sequence += 1;
    _corrections.insert(
      0,
      CorrectionRequest(
        id: 'c$_sequence',
        personId: _signedInId,
        personName: employee.name,
        claimedOut: claimedOut,
        note: note.trim(),
        approved: false,
      ),
    );
  }

  void approveCorrection(String id) {
    final index = _corrections.indexWhere((item) => item.id == id);
    if (index < 0 || _corrections[index].approved) return;
    final request = _corrections[index];
    _corrections[index] = CorrectionRequest(
      id: request.id,
      personId: request.personId,
      personName: request.personName,
      claimedOut: request.claimedOut,
      note: request.note,
      approved: true,
    );
    final shifts = _today[request.personId];
    if (shifts == null || shifts.isEmpty) return;
    final last = shifts.last;
    if (!request.claimedOut.isAfter(last.start)) return;
    if (last.end == null) {
      punchOutPerson(request.personId, request.claimedOut, note: request.note);
      return;
    }
    shifts
      ..removeLast()
      ..add(Shift(start: last.start, end: request.claimedOut));
  }

  bool _isOnFloor(String id) {
    final shifts = _today[id];
    return shifts != null && shifts.isNotEmpty && shifts.last.end == null;
  }

  DateTime? _punchedInAt(String id) {
    if (!_isOnFloor(id)) return null;
    return _today[id]!.last.start;
  }

  DateTime? _lastOut(String id) {
    final shifts = _today[id];
    if (shifts == null || shifts.isEmpty) return null;
    return shifts.last.end;
  }

  bool _isLate(String id) {
    final start = _punchedInAt(id);
    if (start == null || _onLeave.contains(id)) return false;
    return arrivedLate(start);
  }

  DayRecord _loggedRecord(DateTime date) {
    final shifts = _loggedDays[date] ?? const <Shift>[];
    if (shifts.isEmpty) {
      return DayRecord(
        date: date,
        firstIn: null,
        lastOut: null,
        worked: Duration.zero,
        isToday: false,
        upcoming: false,
      );
    }
    var worked = Duration.zero;
    for (final shift in shifts) {
      final end = shift.end;
      if (end != null && end.isAfter(shift.start)) {
        worked += end.difference(shift.start);
      }
    }
    return DayRecord(
      date: date,
      firstIn: shifts.first.start,
      lastOut: shifts.last.end,
      worked: worked,
      isToday: false,
      upcoming: false,
    );
  }

  Duration _worked(String id, DateTime now) {
    final today = dateOnly(now);
    var total = Duration.zero;
    for (final shift in _today[id] ?? const <Shift>[]) {
      if (id == _signedInId && !isSameDay(shift.start, today)) continue;
      total += shift.elapsedAt(now);
    }
    return total;
  }

  void _loadLoggedDays(Map<DateTime, List<Shift>> days) {
    _loggedDays.clear();
    for (final entry in days.entries) {
      final date = dateOnly(entry.key);
      if (entry.value.isEmpty) continue;
      _loggedDays[date] = [for (final shift in entry.value) shift.copy()];
    }
    final today = dateOnly(_clock());
    final live = <Shift>[
      for (final shift in _loggedDays[today] ?? const <Shift>[]) shift.copy(),
    ];
    final open = _openLoggedShift();
    if (open != null && !isSameDay(open.start, today)) {
      live.add(open.copy());
    }
    if (live.isEmpty) {
      _today.remove(_signedInId);
    } else {
      _today[_signedInId] = live;
    }
  }

  Shift? _openLoggedShift() {
    final dates = _loggedDays.keys.toList()..sort();
    for (final date in dates.reversed) {
      final shifts = _loggedDays[date]!;
      for (final shift in shifts.reversed) {
        if (shift.end == null) return shift;
      }
    }
    return null;
  }

  List<Shift> _shiftsOn(DateTime date, DateTime now) {
    if (isSameDay(date, dateOnly(now))) {
      return [
        for (final shift in _today[_signedInId] ?? const <Shift>[])
          if (isSameDay(shift.start, date)) shift.copy(),
      ];
    }
    return [
      for (final shift in _loggedDays[date] ?? const <Shift>[]) shift.copy(),
    ];
  }

  void _mirrorLogged() {
    final shifts = _today[_signedInId];
    final today = dateOnly(_clock());
    if (shifts == null) {
      _loggedDays.remove(today);
      return;
    }
    final todayShifts = <Shift>[
      for (final shift in shifts)
        if (isSameDay(shift.start, today)) shift.copy(),
    ];
    if (todayShifts.isEmpty) {
      _loggedDays.remove(today);
    } else {
      _loggedDays[today] = todayShifts;
    }
    for (final shift in shifts) {
      if (isSameDay(shift.start, today)) continue;
      final day = dateOnly(shift.start);
      final logged = _loggedDays.putIfAbsent(day, () => []);
      final index = logged.lastIndexWhere((item) => item.start == shift.start);
      if (index < 0) {
        logged.add(shift.copy());
      } else {
        logged[index] = shift.copy();
      }
    }
  }
}
