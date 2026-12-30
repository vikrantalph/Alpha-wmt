import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app_const.dart';
import '../../data/api/studio_api.dart';
import '../../data/chat/chat_directory.dart';
import '../../data/music/music_controller.dart';
import '../../data/youtube/youtube_controller.dart';
import '../../data/firestore/activity_log.dart';
import '../../data/firestore/office_directory.dart';
import '../../data/firestore/task_directory.dart';
import '../../data/firestore/user_directory.dart';
import '../../data/local/session_store.dart';
import '../../data/location/studio_location.dart';
import '../../data/notifications/admin_alerts.dart';
import '../../data/notifications/late_punch_alerts.dart';
import '../../data/notifications/device_activity.dart';
import '../../data/notifications/agency_push.dart';
import '../../data/notifications/notify_prefs.dart';
import '../../data/notifications/punch_reminders.dart';
import '../../data/notifications/windows_activity_alerts.dart';
import '../../data/notifications/task_notifications.dart';
import '../../data/repositories/studio_repository.dart';
import '../../data/time/trusted_time.dart';
import '../../domain/models/chat.dart';
import '../../domain/models/workforce.dart';
import '../core/format.dart';

class SessionController extends ChangeNotifier {
  SessionController({
    StudioRepository? repository,
    StudioApi? api,
    SessionStore? store,
  }) : _repository = repository ?? StudioRepository(),
       _api = api ?? StudioApi(),
       _store = store ?? SessionStore();

  final StudioRepository _repository;
  final StudioApi _api;
  final SessionStore _store;
  String? savedEmployeeId;
  ChatDirectory? chat;

  /// Desktop music, kept here so it plays across tabs.
  MusicController? music;

  /// Shared YouTube links, kept with the session.
  YoutubeController? videos;

  static const mockLocationMessage =
      'Mock location detected. Blocked for 10 days or please contact to HR department.';

  static const closedTaskMessage = 'This task stays closed after punch out.';

  StudioTab tab = StudioTab.floor;
  bool mockLocation = false;
  TaskFilter filter = TaskFilter.all;
  Shift? pendingMissed;
  bool refreshing = false;
  String department = '';

  Employee get employee => _repository.employee;

  bool get isAdmin {
    final id = _repository.account?.employeeId;
    if (id == null || id.isEmpty) return false;
    return AppConst.isAdmin(id);
  }

  bool get needsDepartment =>
      _repository.account != null && department.trim().isEmpty && !isAdmin;

  List<String> get careDepartmentNames {
    final id = _repository.account?.employeeId.trim().toUpperCase() ?? '';
    if (id.isEmpty) return const [];
    return [
      for (final item in AppConst.departments)
        if (item.leadId.trim().toUpperCase() == id) item.name,
    ];
  }

  bool get isCare => careDepartmentNames.isNotEmpty;

  /// Admins, the creative team, and client servicing can create projects.
  /// Other people can open Projects to see projects they are tagged on.
  bool get canManageProjects =>
      isAdmin ||
      AppConst.isCreativeTeam(department) ||
      AppConst.isClientServicing(department);

  bool get canOpenProjects => true;

  /// Anyone except an admin may give a task to anyone in the studio.
  bool get assignsEveryone => !isAdmin;

  Future<void> _readDepartment() async {
    final id = _repository.account?.employeeId;
    if (id == null || id.isEmpty) {
      department = '';
      return;
    }
    department = await UserDirectory.departmentOf(id) ?? '';
  }

  Future<String?> chooseDepartment(String name) async {
    final id = _repository.account?.employeeId;
    final trimmed = name.trim();
    if (id == null || id.isEmpty) return 'Sign in again.';
    if (trimmed.isEmpty) return 'Choose a department.';
    final saved = await UserDirectory.saveDepartment(
      employeeId: id,
      department: trimmed,
    );
    if (!saved) return 'Department was not saved.';
    department = trimmed;
    notifyListeners();
    return null;
  }

  StaffAccount? get account => _repository.account;

  List<WorkTask> get tasks => _repository.tasks;

  List<WorkTask> get myTasks => _repository.tasks;

  List<FloorStatus> get roster => _repository.roster(now);

  bool get isOnFloor => _repository.isOnFloor;

  DateTime? get punchedInAt => _repository.punchedInAt;

  List<Shift> get todayShifts => _repository.shiftsToday(now);

  DateTime get now => _repository.now;

  Duration get todayWorked => _repository.workedToday(now);

  Duration get weekWorked => _repository.workedThisWeek(now);

  Duration get monthWorked => _repository.workedThisMonth(now);

  List<FloorMate> get floor => _repository.floorMates(now);

  List<DayLog> get weekLog => _repository.weekLog(now);

  List<Shift> shiftsOn(DateTime date) => _repository.shiftsOn(date);

  List<DayRecord> get week => _repository.week(now);

  List<DayRecord> get month => _repository.month(now);

  List<CorrectionRequest> get corrections => _repository.corrections;

  List<WorkTask> get pendingToday =>
      myTasks.where((task) => !task.done && _isToday(task)).toList();

  List<WorkTask> get upcoming =>
      myTasks.where((task) => !task.done && !_isFuture(task)).toList();

  int get openToday =>
      myTasks.where((task) => _isToday(task) && !task.done).length;

  int get todayCount => myTasks.where(_isToday).length;

  int get todayDone =>
      myTasks.where((task) => _isToday(task) && task.done).length;

  List<WorkTask> get visibleTasks {
    return myTasks.where((task) => _matches(task, filter)).toList();
  }

  int countFor(TaskFilter value) {
    return myTasks.where((task) => _matches(task, value)).length;
  }

  bool _matches(WorkTask task, TaskFilter value) {
    return switch (value) {
      TaskFilter.all => _onDesk(task),
      TaskFilter.open => _onDesk(task) && !task.done,
      TaskFilter.done => _onDesk(task) && task.done,
      TaskFilter.previous => _isPrevious(task),
      TaskFilter.upcoming => _isFuture(task),
    };
  }

  /// Today, plus any older task that is still open.
  bool onDesk(WorkTask task) => _onDesk(task);

  bool _onDesk(WorkTask task) {
    if (_isFuture(task)) return false;
    if (_isToday(task)) return true;
    if (task.done && _completedToday(task)) return true;
    return !task.done && _isPrevious(task);
  }

  bool _completedToday(WorkTask task) {
    final completed = task.completedOn;
    return completed != null && isSameDay(completed, now);
  }

  bool showsToday(WorkTask task) => _isToday(task);

  bool isFutureTask(WorkTask task) => _isFuture(task);

  bool _isFuture(WorkTask task) {
    final planned = task.onDate;
    if (planned == null) return false;
    return dateOnly(planned).isAfter(dateOnly(now));
  }

  bool _isToday(WorkTask task) {
    final planned = task.onDate;
    if (planned != null) return isSameDay(planned, now);
    if (task.today && !task.done) return true;
    final created = task.createdOn;
    if (created == null) return task.today;
    return isSameDay(created, now);
  }

  bool _isPrevious(WorkTask task) {
    if (_isFuture(task)) return false;
    final planned = task.onDate;
    if (planned != null) return dateOnly(planned).isBefore(dateOnly(now));
    final created = task.createdOn;
    if (created == null) return false;
    return dateOnly(created).isBefore(dateOnly(now));
  }

  Future<void> reloadTasks() async {
    final id = _repository.account?.employeeId;
    if (id == null || id.isEmpty) return;
    final saved = await TaskDirectory.load(id);
    if (saved == null) return;
    _repository.replaceTasks(saved);
    final changed = _repository.promotePlannedTasks(now);
    notifyListeners();
    if (changed > 0) unawaited(_uploadTasks());
  }

  /// Moves tasks planned for today into today's list.
  void settlePlannedTasks() {
    if (_repository.promotePlannedTasks(now) == 0) return;
    notifyListeners();
    _uploadTasks();
  }

  String? _chatRoomToOpen;

  /// Switches to chat and asks the shell to open [roomId].
  void openChatRoom(String roomId) {
    _chatRoomToOpen = roomId;
    tab = StudioTab.chat;
    notifyListeners();
  }

  /// The room asked for by [openChatRoom], once.
  String? takeChatRoom() {
    final id = _chatRoomToOpen;
    _chatRoomToOpen = null;
    return id;
  }

  /// Activity items newer than the last time this person opened Activity.
  int activityUnread = 0;

  DateTime? _activitySeenAt;
  Timer? _activityPoll;

  void selectTab(StudioTab value) {
    if (tab == value) return;
    // Leaving chat closes the open room, so coming back starts fresh.
    if (tab == StudioTab.chat) chat?.closeRoom();
    tab = value;
    notifyListeners();
    // Activity marks itself seen after the list loads, like chat.
    if (value != StudioTab.activity) {
      unawaited(refreshActivityUnread());
    }
  }

  /// Last time Activity was opened; used to highlight new rows.
  DateTime? get activitySeenAt => _activitySeenAt;

  Future<void> refreshActivityUnread() async {
    final account = _repository.account;
    if (account == null || account.employeeId.trim().isEmpty) {
      if (activityUnread != 0) {
        activityUnread = 0;
        notifyListeners();
      }
      return;
    }
    if (tab == StudioTab.activity) {
      if (activityUnread != 0) {
        activityUnread = 0;
        notifyListeners();
      }
      return;
    }
    final count = await ActivityLog.unreadCount(
      employeeId: account.employeeId,
      admin: isAdmin,
      since: _activitySeenAt,
    );
    if (activityUnread == count) return;
    activityUnread = count;
    notifyListeners();
  }

  /// Clears the badge after the Activity tab is opened.
  Future<void> markActivitySeen({DateTime? newest}) async {
    final account = _repository.account;
    if (account == null || account.employeeId.trim().isEmpty) return;
    final at = newest ?? DateTime.now();
    final previous = _activitySeenAt;
    if (previous != null && !at.isAfter(previous) && activityUnread == 0) {
      return;
    }
    _activitySeenAt = previous == null || at.isAfter(previous) ? at : previous;
    activityUnread = 0;
    notifyListeners();
    await _store.saveActivitySeen(account.employeeId, _activitySeenAt!);
  }

  Future<void> _loadActivitySeen() async {
    final id = _repository.account?.employeeId;
    if (id == null || id.isEmpty) {
      _activitySeenAt = null;
      activityUnread = 0;
      _stopActivityPoll();
      return;
    }
    _activitySeenAt = await _store.readActivitySeen(id);
    if (_activitySeenAt == null) {
      // First open: start clean so old history does not fill the badge.
      _activitySeenAt = DateTime.now();
      activityUnread = 0;
      await _store.saveActivitySeen(id, _activitySeenAt!);
    } else {
      await refreshActivityUnread();
    }
    _startActivityPoll();
  }

  void _startActivityPoll() {
    _activityPoll?.cancel();
    _activityPoll = Timer.periodic(const Duration(seconds: 20), (_) {
      unawaited(refreshActivityUnread());
    });
  }

  void _stopActivityPoll() {
    _activityPoll?.cancel();
    _activityPoll = null;
  }

  void selectFilter(TaskFilter value) {
    if (filter == value) return;
    filter = value;
    notifyListeners();
  }

  Future<bool> restore() async {
    savedEmployeeId = await _store.readEmployeeId();
    final account = await _store.readLogin();
    if (account == null) return false;
    if (await UserDirectory.isBlocked(account.employeeId)) {
      await _store.clearLogin();
      await AgencyPush.forget();
      return false;
    }
    final days = await _store.readDaily(account.employeeId);
    _repository.applyAccount(account, days: days);
    mockLocation = await UserDirectory.isMockLocation(account.employeeId);
    await NotifyPrefs.load(account.employeeId);
    await syncPunchState();
    await _persistSession(account.employeeId);
    final saved = await TaskDirectory.load(account.employeeId);
    if (saved != null) _repository.replaceTasks(saved);
    _repository.promotePlannedTasks(now);
    await _readDepartment();
    bindStudioListeners();
    unawaited(AgencyPush.publishWhenReady());
    await _loadActivitySeen();
    notifyListeners();
    return true;
  }

  Future<String?> signIn(String code) async {
    final LoginOutcome outcome;
    try {
      outcome = await _api.loginById(code.trim());
    } on Object catch (error, stack) {
      debugPrint('Studio login failed: $error\n$stack');
      return 'Could not reach the studio.';
    }
    final account = outcome.account;
    if (!outcome.accepted || account == null) return outcome.message;
    if (await UserDirectory.isBlocked(account.employeeId)) {
      return 'Please contact to HR department.';
    }
    final admin = AppConst.isAdmin(account.employeeId);
    final desktop =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows;
    if (!desktop &&
        !admin &&
        await UserDirectory.hasDeviceLogin(account.employeeId)) {
      return 'New Device found please contact to HR Department';
    }
    Map<DateTime, List<Shift>> days = {};
    try {
      days = await _store.readDaily(account.employeeId);
    } on Object catch (error, stack) {
      debugPrint('Saved punches were not read: $error\n$stack');
    }
    _repository.applyAccount(account, days: days);
    savedEmployeeId = account.employeeId;
    try {
      await syncPunchState();
      await _persistSession(account.employeeId);
      await UserDirectory.ensure(
        account,
        fcmToken: desktop && defaultTargetPlatform == TargetPlatform.windows
            ? null
            : await AgencyPush.currentToken(),
        recordDevice: !desktop,
        software: desktop,
      );
      mockLocation = await UserDirectory.isMockLocation(account.employeeId);
      await NotifyPrefs.load(account.employeeId);
      final saved = await TaskDirectory.load(account.employeeId);
      if (saved != null && saved.isNotEmpty) _repository.replaceTasks(saved);
      await _readDepartment();
    } on Object catch (error, stack) {
      debugPrint('Sign-in continued after a local error: $error\n$stack');
    }
    bindStudioListeners();
    alignReminders();
    unawaited(AgencyPush.publishWhenReady());
    await _loadActivitySeen();
    notifyListeners();
    return null;
  }

  Future<String?> refreshLogin() async {
    final id = _repository.account?.employeeId ?? savedEmployeeId;
    if (id == null || id.isEmpty) return 'Employee ID is missing.';
    if (refreshing) return null;
    refreshing = true;
    notifyListeners();
    try {
      final outcome = await _api.loginById(id);
      final account = outcome.account;
      if (!outcome.accepted || account == null) return outcome.message;
      final days = _repository.loggedDays();
      _repository.applyAccount(account, days: days);
      savedEmployeeId = account.employeeId;
      await syncPunchState();
      await _persistSession(account.employeeId);
      await AgencyPush.refreshToken();
      alignReminders();
      return null;
    } on Object {
      return 'Could not reach the studio.';
    } finally {
      refreshing = false;
      notifyListeners();
    }
  }

  void bindAdminAlerts() {
    bindStudioListeners();
  }

  /// Starts admin, chat, and device listeners as soon as a login is restored,
  /// including while the welcome screen is still showing.
  void bindStudioListeners() {
    final account = _repository.account;
    final id = account?.employeeId;
    if (account == null || id == null || id.isEmpty) {
      unawaited(AdminAlerts.stop());
      unawaited(LatePunchAlerts.stop());
      unawaited(WindowsActivityAlerts.stop());
      unawaited(WindowsTaskAlerts.stop());
      unawaited(DeviceActivity.stop());
      _stopChat();
      return;
    }
    unawaited(AdminAlerts.watch(id));
    unawaited(LatePunchAlerts.watch(id));
    unawaited(WindowsActivityAlerts.watch(id));
    unawaited(WindowsTaskAlerts.watch(id));
    unawaited(DeviceActivity.start(id));
    final current = chat;
    if (current == null || current.me != chatKey(id)) {
      current?.dispose();
      chat = ChatDirectory(meId: id, meName: account.name)..start();
    }
    final desktop =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows;
    if (!desktop) {
      music?.dispose();
      music = null;
      videos?.dispose();
      videos = null;
      notifyListeners();
      return;
    }
    if (current != null && current.me == chatKey(id) && music != null) return;
    music?.dispose();
    videos?.dispose();
    music = MusicController(meId: id, myName: account.name);
    videos = YoutubeController(meId: id, myName: account.name);
    notifyListeners();
  }

  void _stopChat() {
    chat?.dispose();
    chat = null;
    music?.dispose();
    music = null;
    videos?.dispose();
    videos = null;
  }

  Future<void> signOut() async {
    final employeeId = _repository.account?.employeeId ?? '';
    await AdminAlerts.stop();
    await LatePunchAlerts.stop();
    await WindowsActivityAlerts.stop();
    await WindowsTaskAlerts.stop();
    await DeviceActivity.stop();
    _stopChat();
    await PunchReminders.clear();
    if (employeeId.isNotEmpty) await AgencyPush.releaseDevice(employeeId);
    await _store.clearLogin();
    await AgencyPush.forget();
    _stopActivityPoll();
    _activitySeenAt = null;
    activityUnread = 0;
    _repository.account = null;
    department = '';
    pendingMissed = null;
    tab = StudioTab.floor;
    notifyListeners();
  }

  Future<void> acknowledgeMissedPunch() async {
    final id = _repository.account?.employeeId;
    pendingMissed = null;
    tab = StudioTab.floor;
    if (id != null) await _store.clearMissedNotice(id);
    notifyListeners();
  }

  Future<void> _persistSession(String employeeId) async {
    pendingMissed = _repository.pendingPunchOut();
    await _store.clearMissedNotice(employeeId);
    final current = _repository.account;
    if (current == null) return;
    await _store.saveLogin(current);
    await _store.saveDaily(current.employeeId, _repository.loggedDays());
    await AgencyPush.publishWhenReady();
  }

  Future<void> resetSession() async {
    await PunchReminders.clear();
    await _store.clearAll();
    await AgencyPush.forget();
    _stopActivityPoll();
    _activitySeenAt = null;
    activityUnread = 0;
    savedEmployeeId = null;
    pendingMissed = null;
    mockLocation = false;
    tab = StudioTab.floor;
    _repository.clearLocalPunches();
    notifyListeners();
  }

  /// Reads this user's mock-location lock and keeps the session in step with it.
  Future<String> checkMockLocation() async {
    final id = _repository.account?.employeeId;
    if (id == null || id.isEmpty) return 'Sign in again.';
    final status = await UserDirectory.readMockLocation(id);
    if (status == null) return 'Could not check mock location.';
    mockLocation = status.locked;
    notifyListeners();
    if (!status.locked) {
      return 'Mock location is not blocking this user. Punch in, punch out, and new tasks are open.';
    }
    final until = status.until;
    final when = until == null
        ? 'until an admin clears it'
        : 'until ${formatDay(until)} ${formatHm(until)}';
    return 'Mock location is blocking this user $when. Punch in, punch out, and new tasks stay locked.';
  }

  /// Null when this user may punch. The mock-location flag is read before GPS.
  Future<String?> blockIfMockLocation() async {
    final id = _repository.account?.employeeId;
    if (id == null || id.isEmpty) return 'Sign in again.';
    final status = await UserDirectory.readMockLocation(id);
    final locked = status == null ? mockLocation : status.locked;
    if (mockLocation != locked) {
      mockLocation = locked;
      notifyListeners();
    }
    if (!locked) return null;
    return mockLocationMessage;
  }

  Future<LocationGate> gatePunch({required bool punchingIn}) async {
    final blocked = await blockIfMockLocation();
    if (blocked != null) {
      return LocationGate(mocked: true, message: blocked);
    }
    if (punchingIn &&
        (_repository.account?.employeeId.trim().toUpperCase() ?? '') ==
            'AT05') {
      return const LocationGate(meters: 1);
    }
    final gate = await StudioLocation.check();
    if (gate.prompt != null) return gate;
    final id = _repository.account?.employeeId;
    if (id == null) return gate;
    if (gate.mocked) {
      await UserDirectory.setMockLocation(id, mocked: true);
      mockLocation = true;
      notifyListeners();
      return const LocationGate(mocked: true, message: mockLocationMessage);
    }
    if (gate.message != null) return gate;
    final flagged = mockLocation || await UserDirectory.isMockLocation(id);
    if (!flagged) return gate;
    mockLocation = true;
    notifyListeners();
    return const LocationGate(mocked: true, message: mockLocationMessage);
  }

  /// Punches [employeeId] in from wherever this person is. No GPS read.
  /// Distance is 1 m so the studio accepts it as inside the office.
  Future<String?> punchInEmployee({
    required String employeeId,
    required String name,
    String note = 'Punched in by admin',
  }) async {
    final account = _repository.account;
    final id = employeeId.trim();
    if (account == null || account.token.isEmpty) return 'Sign in again.';
    if (id.isEmpty) return 'Employee ID is missing.';
    final at = await TrustedTime.now();
    if (at == null) return TrustedTime.unavailableMessage;
    if (await _alreadyPunchedInToday(id, at)) {
      return '$name is already punched in.';
    }
    try {
      final signedIn = await _api.loginById(id);
      final token = signedIn.account?.token ?? '';
      if (!signedIn.accepted || token.isEmpty) {
        return signedIn.message;
      }
      final failure = await _api.punchInOut(
        token: token,
        employeeId: id,
        type: 'IN',
        distance: 1,
      );
      if (failure != null) return failure;
    } on Object {
      return 'Could not reach the studio.';
    }
    await UserDirectory.recordNamedPunch(
      employeeId: id,
      name: name,
      type: 'IN',
      at: at,
      note: note,
    );
    _log(
      ActivityKind.punchIn,
      '$_myName punched in $name at ${formatHm(at)}.',
      targetId: id,
      targetName: name,
    );
    return null;
  }

  /// Records a late punch in Firebase. The studio has no late-approval API.
  /// Only an admin can do this.
  Future<String?> approveLatePunch({
    required String employeeId,
    required String name,
  }) async {
    if (!isAdmin) return 'Only an admin can approve a late punch in.';
    final id = employeeId.trim();
    if (id.isEmpty) return 'Employee ID is missing.';
    final at = await TrustedTime.now();
    if (at == null) return TrustedTime.unavailableMessage;
    final saved = await UserDirectory.recordNamedPunch(
      employeeId: id,
      name: name,
      type: 'IN',
      at: at,
      note: 'Late approval',
    );
    if (!saved) return 'Late approval was not saved.';
    _log(
      ActivityKind.punchIn,
      '$_myName approved a late punch in for $name.',
      targetId: id,
      targetName: name,
    );
    return null;
  }

  static const desktopPunchInMessage =
      'Punch in is not allowed on desktop. Please punch in from the mobile app.';

  bool get canPunchInHere =>
      defaultTargetPlatform != TargetPlatform.macOS &&
      defaultTargetPlatform != TargetPlatform.windows;

  Future<String?> punchIn(double distance) async {
    if (!canPunchInHere) return desktopPunchInMessage;
    if (isOnFloor || _savingPunch) return 'You are already punched in.';
    final blocked = await blockIfMockLocation();
    if (blocked != null) return blocked;
    final now = await TrustedTime.now();
    if (now == null) return TrustedTime.unavailableMessage;
    final id = _repository.account?.employeeId;
    if (id != null && id.isNotEmpty) {
      final cover = punchCoverMessage(await OfficeDirectory.coverOn(id, now));
      if (cover != null) return cover;
    }
    if (AppConst.punchInTooLate(now, employeeId: id ?? '')) {
      final account = _repository.account;
      if (account != null) {
        unawaited(
          LatePunchAlerts.request(
            employeeId: account.employeeId,
            name: account.name,
            at: now,
          ),
        );
      }
      return 'Punch in not allowed. Please contact the HR department.';
    }
    if (isOnFloor) return 'You are already punched in.';
    if (id != null && id.isNotEmpty && await _alreadyPunchedInToday(id, now)) {
      await syncPunchState();
      notifyListeners();
      return 'You are already punched in.';
    }
    return _commitPunch(
      type: 'IN',
      distance: distance,
      punchingIn: true,
      at: now,
    );
  }

  /// True when today's latest punch for [employeeId] is still an open punch in.
  Future<bool> _alreadyPunchedInToday(String employeeId, [DateTime? at]) async {
    final now = at ?? await TrustedTime.now() ?? DateTime.now();
    final start = dateOnly(now);
    final marks = await OfficeDirectory.punches(
      start,
      start.add(const Duration(days: 1)),
    );
    if (marks == null) return false;
    final id = employeeId.trim().toUpperCase();
    final mine = [
      for (final mark in marks)
        if (mark.employeeId.trim().toUpperCase() == id) mark,
    ];
    final shifts = OfficeDirectory.pairShifts(mine);
    return shifts.any((shift) => shift.end == null);
  }

  Future<String?> punchOut(
    double distance, {
    String? note,
    String? pendingReason,
    bool moveNextDay = false,
  }) async {
    if (_savingPunch) return 'Punch out is already being saved.';
    final now = await TrustedTime.now();
    if (now == null) return TrustedTime.unavailableMessage;
    final pending = _repository.pendingPunchOut();
    if (pending != null && !isSameDay(pending.start, now)) {
      return closePendingPunchOut();
    }
    if (!isOnFloor) return 'You are not punched in.';
    final reason = pendingReason?.trim();
    final hasReason = reason != null && reason.isNotEmpty;
    if (hasReason || moveNextDay) {
      _repository.carryOpenTasks(
        pendingReason: reason,
        moveNextDay: moveNextDay,
      );
      final saved = await _uploadTasks();
      if (moveNextDay && !saved) {
        await reloadTasks();
        return 'Tasks were not moved to the next day.';
      }
      if (moveNextDay) {
        _log(
          ActivityKind.taskAdded,
          '$_myName moved open tasks to the next day.',
        );
      } else if (hasReason) {
        _log(
          ActivityKind.taskAdded,
          '$_myName marked open tasks as still open: $reason.',
        );
      }
      notifyListeners();
    }
    return _commitPunch(
      type: 'OUT',
      distance: distance,
      punchingIn: false,
      note: note,
      at: now,
    );
  }

  /// Saves a forgotten punch out in Firebase. The studio punch-out API is not called.
  /// The out time is 11:59 PM on the punch-in day.
  Future<String?> closePendingPunchOut() async {
    final account = _repository.account;
    if (account == null || account.token.isEmpty) return 'Sign in again.';
    final open = _repository.pendingPunchOut();
    if (open == null) {
      pendingMissed = null;
      notifyListeners();
      return null;
    }
    final at = DateTime(
      open.start.year,
      open.start.month,
      open.start.day,
      23,
      59,
    );
    final saved = await UserDirectory.recordPunch(
      account: account,
      type: 'OUT',
      distance: 1,
      at: at,
      note: 'Punch out missed',
    );
    if (!saved) return 'Punch out was not saved.';
    _log(
      ActivityKind.punchOut,
      '$_myName closed a missed punch out for ${formatDay(at)}.',
    );
    _repository.punchOutMissed(at);
    _repository.rememberPunch(_repository.isOnFloor);
    pendingMissed = _repository.pendingPunchOut();
    _savePunch();
    notifyListeners();
    alignReminders();
    return null;
  }

  /// Reads stored punches and keeps a previous day's open punch waiting for punch out.
  Future<void> syncPunchState() async {
    final account = _repository.account;
    if (account == null) return;
    final now = DateTime.now();
    final today = dateOnly(now);
    final marks = await OfficeDirectory.punches(
      today.subtract(const Duration(days: 60)),
      today.add(const Duration(days: 1)),
    );
    if (marks != null) {
      final id = account.employeeId.trim().toUpperCase();
      final mine = [
        for (final mark in marks)
          if (mark.employeeId.trim().toUpperCase() == id) mark,
      ];
      final shifts = OfficeDirectory.pairShifts(mine);
      Shift? openBefore;
      Shift? openToday;
      for (final shift in shifts.reversed) {
        if (shift.end != null) continue;
        if (dateOnly(shift.start).isBefore(today)) {
          openBefore ??= shift;
        } else if (isSameDay(shift.start, today)) {
          openToday ??= shift;
        }
      }
      if (openBefore != null) {
        _repository.ensurePendingPunch(openBefore.start);
      } else {
        final pending = _repository.pendingPunchOut();
        if (pending != null) {
          DateTime? lastOut;
          for (final shift in shifts.reversed) {
            if (shift.end != null) {
              lastOut = shift.end;
              break;
            }
          }
          if (lastOut != null && !lastOut.isBefore(pending.start)) {
            _repository.punchOutMissed(lastOut);
          }
        }
        if (openToday != null && !_repository.isOnFloor) {
          _repository.punchIn(openToday.start);
        } else if (mine.isEmpty &&
            account.punchedIn &&
            !_repository.isOnFloor &&
            _repository.pendingPunchOut() == null) {
          _repository.punchIn(now);
        }
      }
    } else if (account.punchedIn &&
        !_repository.isOnFloor &&
        _repository.pendingPunchOut() == null) {
      _repository.punchIn(now);
    }
    pendingMissed = _repository.pendingPunchOut();
    _repository.rememberPunch(_repository.isOnFloor);
  }

  bool _savingPunch = false;

  Future<String?> _commitPunch({
    required String type,
    required double distance,
    required bool punchingIn,
    String? note,
    DateTime? at,
  }) async {
    final account = _repository.account;
    if (account == null || account.token.isEmpty) return 'Sign in again.';
    if (punchingIn && mockLocation) return mockLocationMessage;
    if (_savingPunch) {
      return punchingIn
          ? 'You are already punched in.'
          : 'Punch out is already being saved.';
    }
    if (punchingIn && isOnFloor) return 'You are already punched in.';
    if (!punchingIn && !isOnFloor) return 'You are not punched in.';
    _savingPunch = true;
    try {
      final punchedAt = at ?? await TrustedTime.now();
      if (punchedAt == null) return TrustedTime.unavailableMessage;
      try {
        final failure = await _api.punchInOut(
          token: account.token,
          employeeId: account.employeeId,
          type: type,
          distance: distance,
        );
        if (failure != null) return failure;
      } on Object {
        return 'Could not reach the studio.';
      }
      await UserDirectory.recordPunch(
        account: account,
        type: type,
        distance: distance,
        at: punchedAt,
        note: note,
      );
      if (punchingIn) {
        _repository.punchIn(punchedAt);
        _repository.rememberPunch(true);
      } else {
        _repository.punchOut(punchedAt, note: note);
        _repository.rememberPunch(false);
      }
      _savePunch();
      notifyListeners();
      unawaited(_uploadTasks());
      if (punchingIn) {
        unawaited(AdminAlerts.punchIn(account: account, at: punchedAt));
      }
      _log(
        punchingIn ? ActivityKind.punchIn : ActivityKind.punchOut,
        '$_myName punched ${punchingIn ? 'in' : 'out'} at ${formatHm(punchedAt)}.',
      );
      alignReminders();
      return null;
    } finally {
      _savingPunch = false;
    }
  }

  String get _myName {
    final account = _repository.account;
    if (account == null) return '';
    final name = account.name.trim();
    return name.isEmpty ? account.employeeId : name;
  }

  void _log(
    ActivityKind kind,
    String text, {
    String? targetId,
    String? targetName,
    String ref = '',
  }) {
    final account = _repository.account;
    if (account == null || account.employeeId.trim().isEmpty) return;
    unawaited(
      ActivityLog.record(
        kind: kind,
        text: text,
        actorId: account.employeeId,
        actorName: _myName,
        targetId: targetId,
        targetName: targetName,
        ref: ref,
      ).then((_) => refreshActivityUnread()),
    );
  }

  WorkTask? _myTask(String id) {
    for (final task in _repository.tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  Future<void> _logMentions(WorkTask task, String body) async {
    if (!body.contains('@')) return;
    final account = _repository.account;
    if (account == null) return;
    final people = await OfficeDirectory.people();
    if (people == null) return;
    final me = account.employeeId.trim().toUpperCase();
    await ActivityLog.recordAll([
      for (final person in ActivityLog.mentioned(body, people))
        if (person.employeeId.trim().toUpperCase() != me)
          ActivityEntry(
            kind: ActivityKind.mention,
            text: '$_myName mentioned you on "${task.title}": $body',
            actorId: account.employeeId,
            actorName: _myName,
            targetId: person.employeeId,
            targetName: person.name,
            ref: task.id,
          ),
    ]);
  }

  void studioSettingsSaved() {
    alignReminders();
    notifyListeners();
  }

  void alignReminders() {
    if (_repository.account == null) {
      PunchReminders.clear();
      return;
    }
    final today = dateOnly(DateTime.now());
    DateTime? punchedIn;
    var openToday = false;
    for (final shift in todayShifts) {
      if (punchedIn == null || shift.start.isBefore(punchedIn)) {
        punchedIn = shift.start;
      }
      if (shift.end == null && isSameDay(shift.start, today)) openToday = true;
    }
    PunchReminders.schedule(
      admin: isAdmin,
      openToday: openToday,
      punchedIn: punchedIn,
    );
  }

  void _savePunch() {
    final account = _repository.account;
    if (account == null) return;
    _store.saveLogin(account);
    _store.saveDaily(account.employeeId, _repository.loggedDays());
  }

  Future<bool> _uploadTasks() async {
    final account = _repository.account;
    if (account == null) return false;
    return TaskDirectory.uploadAll(account: account, tasks: _repository.tasks);
  }

  void markTaskDone(String id, {required bool done}) {
    _repository.setTaskDone(id, done: done);
    notifyListeners();
  }

  /// Moves one of this person's tasks to another board column.
  bool setTaskStatus(String id, TaskStatus status) {
    if (mockLocation) return false;
    final task = _myTask(id);
    if (task == null) return false;
    if (task.boardStatus == status) return true;
    if (task.done && status != TaskStatus.done && !canReopen(task)) {
      return false;
    }
    _repository.setTaskStatus(id, status);
    final label = taskStatusLabel(status);
    _log(
      status == TaskStatus.done
          ? ActivityKind.taskClosed
          : task.done
          ? ActivityKind.taskReopened
          : ActivityKind.taskAdded,
      status == TaskStatus.done
          ? '$_myName closed "${task.title}".'
          : '$_myName moved "${task.title}" to $label.',
      ref: task.id,
    );
    _uploadTasks();
    notifyListeners();
    return true;
  }

  /// A closed task for a punched-out day stays closed.
  /// Upcoming tasks can still be marked or unmarked.
  bool canReopen(WorkTask task) {
    if (!task.done || _isFuture(task)) return true;
    final day = _taskDay(task);
    if (day == null) return true;
    return !_repository.punchedOutOn(day);
  }

  DateTime? _taskDay(WorkTask task) {
    final planned = task.onDate;
    if (planned != null) return dateOnly(planned);
    final created = task.createdOn;
    if (created != null) return dateOnly(created);
    if (task.today) return dateOnly(now);
    return null;
  }

  bool toggleTask(String id) {
    if (mockLocation) return false;
    for (final task in _repository.tasks) {
      if (task.id != id) continue;
      if (!canReopen(task)) return false;
      break;
    }
    _repository.toggleTask(id);
    final task = _myTask(id);
    if (task != null) {
      _log(
        task.done ? ActivityKind.taskClosed : ActivityKind.taskReopened,
        '$_myName ${task.done ? 'closed' : 'reopened'} "${task.title}".',
        ref: task.id,
      );
    }
    _uploadTasks();
    notifyListeners();
    return true;
  }

  List<DayNote> notesOn(DateTime date) => _repository.notesOn(date);

  List<WorkTask> tasksOn(DateTime date) => _repository.tasksOn(date);

  /// The day a task belongs on the calendar.
  /// Today uses the same tasks as the Tasks screen.
  List<WorkTask> tasksFor(DateTime date) {
    final day = dateOnly(date);
    return [
      for (final task in myTasks)
        if (_onCalendarDay(task, day)) task,
    ];
  }

  bool _onCalendarDay(WorkTask task, DateTime day) {
    final today = dateOnly(now);
    if (isSameDay(day, today)) return _isToday(task);
    if (_isToday(task) && task.onDate == null) return false;
    final planned = task.onDate;
    if (planned != null) return isSameDay(planned, day);
    final created = task.createdOn;
    if (created != null) return isSameDay(created, day);
    return false;
  }

  void addDayNote(DateTime date, String body) {
    _repository.addDayNote(date, body);
    notifyListeners();
  }

  void removeDayNote(String id) {
    _repository.removeDayNote(id);
    notifyListeners();
  }

  void addPlanTask(DateTime date, String title) {
    if (mockLocation) return;
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    final day = dateOnly(date);
    if (day.isBefore(dateOnly(now))) return;
    _repository.addTask(
      title: trimmed,
      lane: 'Creative',
      assignee: employee.name,
      onDate: day,
    );
    _log(
      ActivityKind.taskAdded,
      '$_myName planned "$trimmed" for ${formatDay(day)}.',
    );
    _uploadTasks();
    notifyListeners();
  }

  void updateTask({
    required String id,
    required String title,
    required TaskPriority priority,
    required String dueLabel,
    String? project,
    DateTime? onDate,
    bool clearOnDate = false,
  }) {
    if (mockLocation) return;
    final name = project?.trim() ?? '';
    final before = _myTask(id)?.title;
    _repository.updateTask(
      id: id,
      title: title,
      priority: priority,
      timeLabel: dueLabel,
      project: name.isEmpty ? null : name,
      clearProject: name.isEmpty,
      onDate: onDate,
      clearOnDate: clearOnDate,
    );
    final updated = _myTask(id);
    if (updated != null) {
      final renamed = before != null && before != updated.title
          ? ' (was "$before")'
          : '';
      _log(
        ActivityKind.taskAdded,
        '$_myName updated "${updated.title}"$renamed.',
        ref: updated.id,
      );
    }
    _uploadTasks();
    notifyListeners();
  }

  void addTask({
    required String title,
    required String lane,
    TaskPriority priority = TaskPriority.normal,
    String dueLabel = 'Today · 17:00',
    String? project,
    DateTime? onDate,
  }) {
    if (mockLocation) return;
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    final planned = onDate == null ? null : dateOnly(onDate);
    if (planned != null && planned.isBefore(dateOnly(now))) return;
    _repository.addTask(
      title: trimmed,
      lane: lane,
      assignee: employee.name,
      priority: priority,
      dueLabel: dueLabel,
      project: project,
      onDate: planned,
    );
    _log(ActivityKind.taskAdded, '$_myName added "$trimmed".');
    filter = TaskFilter.all;
    _uploadTasks();
    notifyListeners();
  }

  void assignTask({
    required String title,
    required String lane,
    required String assignee,
    TaskPriority priority = TaskPriority.normal,
    String dueLabel = 'Today · 17:00',
  }) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    _repository.addTask(
      title: trimmed,
      lane: lane,
      assignee: assignee,
      priority: priority,
      dueLabel: dueLabel,
    );
    _log(
      ActivityKind.taskAssigned,
      assignee.trim() == employee.name.trim()
          ? '$_myName added "$trimmed".'
          : '$_myName assigned "$trimmed" to $assignee.',
    );
    _uploadTasks();
    notifyListeners();
  }

  void reassignTask(String id, String assignee) {
    final task = _myTask(id);
    if (task != null && task.assignee == assignee) return;
    _repository.reassignTask(id, assignee);
    if (task != null) {
      _log(
        ActivityKind.taskAssigned,
        '$_myName handed "${task.title}" to $assignee.',
        ref: task.id,
      );
    }
    _uploadTasks();
    notifyListeners();
  }

  void addComment(String id, String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return;
    _repository.addComment(id, author: employee.name, body: trimmed);
    final task = _myTask(id);
    if (task != null) {
      _log(
        ActivityKind.comment,
        '$_myName commented on "${task.title}": $trimmed',
        ref: task.id,
      );
      unawaited(_logMentions(task, trimmed));
    }
    _uploadTasks();
    notifyListeners();
  }

  void requestCorrection({required DateTime claimedOut, required String note}) {
    if (note.trim().isEmpty) return;
    _repository.requestCorrection(claimedOut: claimedOut, note: note);
    notifyListeners();
  }

  void approveCorrection(String id) {
    _repository.approveCorrection(id);
    notifyListeners();
  }

  void removeTask(String id) {
    final account = _repository.account;
    final task = _myTask(id);
    if (task != null) {
      _log(
        ActivityKind.taskAdded,
        '$_myName deleted "${task.title}".',
        ref: task.id,
      );
    }
    _repository.removeTask(id);
    if (account != null) {
      TaskDirectory.deleteOne(employeeId: account.employeeId, taskId: id);
    }
    notifyListeners();
  }

  /// A future task can be removed. Today and earlier stay.
  bool deleteFutureTask(String id) {
    if (mockLocation) return false;
    WorkTask? task;
    for (final item in myTasks) {
      if (item.id != id) continue;
      task = item;
      break;
    }
    if (task == null || !_isFuture(task)) return false;
    removeTask(id);
    return true;
  }

  void togglePerson(String id) {
    final now = DateTime.now();
    final person = roster.where((item) => item.id == id).firstOrNull;
    if (person == null || person.onLeave) return;
    if (person.inStudio) {
      _repository.punchOutPerson(id, now);
    } else {
      _repository.punchInPerson(id, now);
    }
    notifyListeners();
  }

  void setLeave(String id, {LeaveReason? reason}) {
    _repository.setLeave(id, reason: reason);
    notifyListeners();
  }

  /// Refreshes elapsed time while someone is on the floor.
  void onSecond() {
    if (isOnFloor) notifyListeners();
  }
}
