import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../../app_const.dart';
import '../../../data/firestore/leave_directory.dart';
import '../../../data/firestore/office_directory.dart';
import '../../../data/firestore/user_directory.dart';
import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../home/home_view.dart';
import '../home/punch_dial.dart';
import 'attendance_sheet.dart';
import 'punch_month.dart';
import 'status_mark.dart';

bool get _desktop {
  final platform = defaultTargetPlatform;
  return platform == TargetPlatform.macOS ||
      platform == TargetPlatform.windows;
}

/// Phone punch details fill the screen. Software keeps the half-screen panel.
@visibleForTesting
Size punchHoldPanelSize(Size screen) =>
    _desktop ? Size(screen.width / 2, screen.height) : screen;

/// Phone opens employee details on tap. Software still uses long press.
@visibleForTesting
bool punchHoldOnTap() => !_desktop;

class AdminPunchesView extends StatefulWidget {
  const AdminPunchesView({
    super.key,
    required this.onSignedOut,
    this.departments,
    this.managing = true,
    this.selfPunch = false,
  });

  final VoidCallback onSignedOut;

  /// When set, only people in these departments are shown.
  final List<String>? departments;

  /// Block, punch-in for someone else, and new-device actions.
  final bool managing;

  /// The signed-in person punches themselves in. On for a department lead.
  final bool selfPunch;

  @override
  State<AdminPunchesView> createState() => _AdminPunchesViewState();
}

class _LeftOpen {
  const _LeftOpen({required this.title, this.reason});

  final String title;
  final String? reason;
}

class _PersonDay {
  const _PersonDay({
    required this.employeeId, 
    required this.name,
    required this.shifts,
    required this.late,
    required this.blocked,
    required this.deviceLocked,
    required this.mockLocation,
    this.department = '',
    this.leftOpen = const [],
    this.cover,
  });

  final String employeeId;
  final String name;
  final List<Shift> shifts;
  final bool late;
  final bool blocked;
  final bool deviceLocked;
  final bool mockLocation;
  final String department;
  final List<_LeftOpen> leftOpen;

  /// `leave` or `wfh` when an admin marked today.
  final String? cover;

  bool get away => cover == 'leave' || cover == 'wfh';

  bool get absent => shifts.isEmpty && cover == null;

  bool get punchedIn => shifts.any((shift) => shift.end == null);

  bool get punchedOut =>
      shifts.isNotEmpty && shifts.every((shift) => shift.end != null);

  bool get leftPending => punchedOut && leftOpen.isNotEmpty;
}

enum _PunchList { all, punchedIn, punchedOut, absent }

class _AdminPunchesViewState extends State<AdminPunchesView>
    with ReloadOnRefresh {
  List<_PersonDay> _rows = const [];
  Map<String, List<_LeftOpen>> _todayOpen = const {};
  _PunchList _list = _PunchList.all;
  String _query = '';
  bool _loading = true;
  String? _error;
  String? _busyId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Future<void> reloadView() => _load();

  Future<void> _load() async {
    final now = DateTime.now();
    final start = dateOnly(now);
    final end = start.add(const Duration(days: 1));
    final people = await OfficeDirectory.people();
    final marks = await OfficeDirectory.punches(start, end);
    final tasks = await OfficeDirectory.tasks();
    final statuses = await OfficeDirectory.statuses(start, end);
    if (!mounted) return;
    if (people == null || marks == null) {
      setState(() {
        _loading = false;
        _error = 'Punches were not loaded.';
      });
      return;
    }
    final team = _teamOf(people);
    final teamIds = {for (final person in team) person.employeeId};
    setState(() {
      _loading = false;
      _error = null;
      _rows = _board(
        team,
        [
          for (final mark in marks)
            if (widget.departments == null || teamIds.contains(mark.employeeId))
              mark,
        ],
        tasks ?? const [],
        statuses,
      );
    });
  }

  bool _inScope(String department) {
    final names = widget.departments;
    if (names == null) return true;
    final value = department.trim().toLowerCase();
    return names.any((name) => name.trim().toLowerCase() == value);
  }

  List<OfficePerson> _teamOf(List<OfficePerson> people) {
    return [
      for (final person in people)
        if (_inScope(person.department)) person,
    ];
  }

  List<_PersonDay> _board(
    List<OfficePerson> people,
    List<PunchMark> marks,
    List<OfficeTask> tasks,
    List<DayStatus> statuses,
  ) {
    final byId = <String, List<PunchMark>>{};
    final known = <String, OfficePerson>{
      for (final person in people) person.employeeId: person,
    };
    final names = <String, String>{
      for (final person in people) person.employeeId: person.name,
    };
    for (final mark in marks) {
      byId.putIfAbsent(mark.employeeId, () => []).add(mark);
      names.putIfAbsent(mark.employeeId, () => mark.name);
    }
    final openById = <String, List<_LeftOpen>>{};
    for (final item in tasks) {
      if (!_openToday(item.task)) continue;
      openById
          .putIfAbsent(item.employeeId.trim().toUpperCase(), () => [])
          .add(
            _LeftOpen(title: item.task.title, reason: item.task.pendingReason),
          );
    }
    _todayOpen = openById;
    final coverById = <String, String>{};
    for (final status in statuses) {
      if (!isSameDay(status.day, DateTime.now())) continue;
      coverById[status.employeeId.trim().toUpperCase()] = status.kind;
    }
    final rows = <_PersonDay>[];
    for (final entry in names.entries) {
      if (AppConst.isAdmin(entry.key)) continue;
      final shifts = OfficeDirectory.pairShifts(byId[entry.key] ?? const []);
      final first = shifts.isEmpty ? null : shifts.first.start;
      final approved = shifts.isNotEmpty && _lateApproval(shifts.first.note);
      final person = known[entry.key];
      final punchedOut =
          shifts.isNotEmpty && shifts.every((shift) => shift.end != null);
      rows.add(
        _PersonDay(
          employeeId: entry.key,
          name: entry.value,
          shifts: shifts,
          late: first != null && AppConst.arrivedLate(first) && !approved,
          blocked: person?.blocked ?? false,
          deviceLocked: person?.deviceLocked ?? false,
          mockLocation: person?.mockLocation ?? false,
          department: person?.department ?? '',
          leftOpen: punchedOut
              ? openById[entry.key.trim().toUpperCase()] ?? const []
              : const [],
          cover: coverById[entry.key.trim().toUpperCase()],
        ),
      );
    }
    rows.sort((a, b) {
      if (a.mockLocation != b.mockLocation) return a.mockLocation ? -1 : 1;
      if (a.leftPending != b.leftPending) return a.leftPending ? -1 : 1;
      if (a.late != b.late) return a.late ? -1 : 1;
      final aIn = a.shifts.any((shift) => shift.end == null);
      final bIn = b.shifts.any((shift) => shift.end == null);
      if (aIn != bIn) return aIn ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return rows;
  }

  bool _openToday(WorkTask task) {
    if (task.done) return false;
    final now = DateTime.now();
    final planned = task.onDate;
    if (planned != null) return isSameDay(planned, now);
    if (task.today) return true;
    final created = task.createdOn;
    if (created == null) return false;
    return isSameDay(created, now);
  }

  Future<void> _showLeftOpen(_PersonDay row) {
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: AlphaColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: AlphaColors.line),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.7,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.name,
                  style: AlphaType.body(18, weight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  'Still open',
                  style: AlphaType.mark(
                    11,
                    color: AlphaColors.mist,
                    tracking: 1.2,
                  ),
                ),
                const SizedBox(height: 16),
                for (final task in row.leftOpen) ...[
                  Text(
                    task.title,
                    style: AlphaType.body(15, weight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    task.reason == null || task.reason!.trim().isEmpty
                        ? 'No reason given.'
                        : task.reason!,
                    style: AlphaType.body(14, color: AlphaColors.mist),
                  ),
                  const SizedBox(height: 14),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      'CLOSE',
                      style: AlphaType.mark(
                        13,
                        color: AlphaColors.mute,
                        tracking: 1.2,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _isSelf(String employeeId) {
    final id =
        SessionScope.of(context).account?.employeeId.trim().toUpperCase() ?? '';
    return id.isNotEmpty && employeeId.trim().toUpperCase() == id;
  }

  VoidCallback? _teamPunch(_PersonDay row) {
    if (widget.managing || !widget.selfPunch) return null;
    if (_isSelf(row.employeeId) || row.punchedIn || row.away) return null;
    return () => _punchTeam(row);
  }

  Future<void> _punchTeam(_PersonDay row) async {
    if (_busyId != null || _isSelf(row.employeeId) || row.away) return;
    if (!AppConst.companyHasStarted(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AlphaColors.ink,
          content: Text(
            'Punch in for the team opens at ${AppConst.companyStartLabel}.',
            style: AlphaType.body(14),
          ),
        ),
      );
      return;
    }
    setState(() => _busyId = row.employeeId);
    final failure = await SessionScope.of(context).punchInEmployee(
      employeeId: row.employeeId,
      name: row.name,
      note: 'Punched in by team lead',
    );
    if (!mounted) return;
    setState(() => _busyId = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(
          failure ?? '${row.name} is punched in.',
          style: AlphaType.body(14),
        ),
      ),
    );
    if (failure == null) await _load();
  }

  Future<void> _hold(_PersonDay row) async {
    if (_busyId != null) return;
    HapticFeedback.mediumImpact();
    final phone = !_desktop;
    final action = await showGeneralDialog<_HoldAction>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.black.withValues(alpha: 0.55),
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (context, animation, secondaryAnimation) {
        final size = MediaQuery.sizeOf(context);
        final panel = Material(
          color: AlphaColors.black,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: phone
                  ? null
                  : const Border(left: BorderSide(color: AlphaColors.line)),
            ),
            child: _HoldDialog(
              row: row,
              openTasks:
                  _todayOpen[row.employeeId.trim().toUpperCase()] ?? const [],
            ),
          ),
        );
        final panelSize = punchHoldPanelSize(size);
        if (phone) {
          return SizedBox(
            width: panelSize.width,
            height: panelSize.height,
            child: panel,
          );
        }
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: panelSize.width,
            height: panelSize.height,
            child: panel,
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: phone ? const Offset(0, 1) : const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
    if (action == null || !mounted) return;
    if (action == _HoldAction.leave || action == _HoldAction.wfh) {
      final message = await askDayStatus(
        context,
        employeeId: row.employeeId,
        name: row.name,
        initialKind: action == _HoldAction.wfh ? 'wfh' : 'leave',
      );
      if (message == null || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AlphaColors.ink,
          content: Text(message, style: AlphaType.body(14)),
        ),
      );
      await _load();
      return;
    }
    setState(() => _busyId = row.employeeId);
    final String? failure;
    final String message;
    switch (action) {
      case _HoldAction.punchIn:
        failure = await SessionScope.of(context)
            .punchInEmployee(employeeId: row.employeeId, name: row.name);
        message =
            failure ??
            (row.punchedOut
                ? '${row.name}\'s day has started again.'
                : '${row.name} is punched in.');
      case _HoldAction.late:
        failure = await SessionScope.of(context)
            .approveLatePunch(employeeId: row.employeeId, name: row.name);
        message = failure ?? '${row.name} is punched in.';
      case _HoldAction.block:
        failure = await UserDirectory.setBlocked(row.employeeId, blocked: true)
            ? null
            : 'That change was not saved.';
        message = failure ?? '${row.name} is blocked.';
      case _HoldAction.unblock:
        failure = await UserDirectory.setBlocked(row.employeeId, blocked: false)
            ? null
            : 'That change was not saved.';
        message = failure ?? '${row.name} can sign in again.';
      case _HoldAction.allowDevice:
        failure = await UserDirectory.allowNewDevice(row.employeeId)
            ? null
            : 'That change was not saved.';
        message = failure ?? '${row.name} can sign in on a new device.';
      case _HoldAction.leave:
      case _HoldAction.wfh:
        return;
      case _HoldAction.unrestrict:
        failure =
            await UserDirectory.setMockLocation(row.employeeId, mocked: false)
            ? null
            : 'That change was not saved.';
        message = failure ?? '${row.name} can punch again.';
    }
    if (!mounted) return;
    setState(() => _busyId = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(message, style: AlphaType.body(14)),
      ),
    );
    if (failure == null) await _load();
  }

  int get _punchedInCount => _rows.where((row) => row.punchedIn).length;

  int get _punchedOutCount => _rows.where((row) => row.punchedOut).length;

  int get _absentCount => _rows.where((row) => row.absent).length;

  Future<void> _askWhatsApp() async {
    final choice = await showDialog<_ShareList>(
      context: context,
      builder: (context) => const _ShareChoice(),
    );
    if (choice == null || !mounted) return;
    final people = [
      for (final row in _rows)
        if (switch (choice) {
          _ShareList.late => row.late,
          _ShareList.absent => row.absent,
          _ShareList.onTime => row.shifts.isNotEmpty && !row.late,
        })
          row,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    if (people.isEmpty) {
      _tell('No one is in that list.');
      return;
    }
    final text = _shareText(choice, people);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _tell('Copied. Send it on WhatsApp.');
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    try {
      await SharePlus.instance.share(
        ShareParams(text: text, sharePositionOrigin: origin),
      );
    } on Object catch (error, stack) {
      debugPrint('Punch list was not shared: $error\n$stack');
    }
  }

  void _tell(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(message, style: AlphaType.body(14)),
      ),
    );
  }

  String _shareText(_ShareList choice, List<_PersonDay> people) {
    final title = switch (choice) {
      _ShareList.late => 'Late',
      _ShareList.absent => 'Absent',
      _ShareList.onTime => 'On time',
    };
    final lines = <String>[title, formatSlashDate(DateTime.now()), ''];
    for (var i = 0; i < people.length; i++) {
      final row = people[i];
      lines.add('${i + 1}. ${row.name}');
      if (row.shifts.isEmpty) {
        lines.add('No punch');
      } else {
        final lateBy = row.late ? _lateByLabel(row.shifts.first.start) : null;
        if (lateBy != null) lines.add(lateBy);
        for (final shift in row.shifts) {
          lines.add('In ${formatHm(shift.start)}');
          lines.add(
            'Out ${shift.end == null ? 'Still in' : formatHm(shift.end!)}',
          );
          final by = _punchedBy(shift.note);
          if (by != null) lines.add(by);
        }
      }
      if (i < people.length - 1) lines.add('');
    }
    return lines.join('\n');
  }

  Future<void> _openSheet() async {
    final month = await askAttendanceMonth(context);
    if (month == null || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => AttendanceSheet(month: month),
      ),
    );
    if (mounted) await _load();
  }

  List<_PersonDay> get _visible {
    final needle = _query.trim().toLowerCase();
    final listed = switch (_list) {
      _PunchList.all => _rows,
      _PunchList.punchedIn => [
        for (final row in _rows)
          if (row.punchedIn) row,
      ],
      _PunchList.punchedOut => [
        for (final row in _rows)
          if (row.punchedOut) row,
      ],
      _PunchList.absent => [
        for (final row in _rows)
          if (row.absent) row,
      ],
    };
    if (needle.isEmpty) return listed;
    return [
      for (final row in listed)
        if (row.name.toLowerCase().contains(needle) ||
            row.employeeId.toLowerCase().contains(needle))
          row,
    ];
  }

  bool get _narrowed => _list != _PunchList.all || _query.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final inCount = _punchedInCount;
    final outCount = _punchedOutCount;
    final awayCount = _rows.where((row) => row.away).length;
    final lateCount = _rows.where((row) => row.late).length;
    final present = inCount + outCount;
    final share = _rows.isEmpty ? 0.0 : present / _rows.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 20, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: GestureDetector(
                  onLongPress: () => askFloorReset(context, widget.onSignedOut),
                  onSecondaryTap: _desktop
                      ? () => askFloorReset(context, widget.onSignedOut)
                      : null,
                  behavior: HitTestBehavior.opaque,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${widget.departments == null ? 'STUDIO' : 'TEAM'}'
                        '  ·  ${weekdayShort(now)} ${now.day} ${monthShort(now)}',
                        style: AlphaType.mark(
                          11,
                          color: AlphaColors.mist,
                          tracking: 2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text('Punch', style: AlphaType.display(44)),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _RefreshPunch(
                  onRefresh: () async {
                    final session = SessionScope.of(context);
                    final messenger = ScaffoldMessenger.of(context);
                    final message = await session.refreshLogin();
                    if (!mounted) return;
                    await _load();
                    if (!mounted || message == null) return;
                    messenger.showSnackBar(
                      SnackBar(
                        backgroundColor: AlphaColors.ink,
                        content: Text(message, style: AlphaType.body(14)),
                      ),
                    );
                  },
                ),
              ),
              if (widget.managing) ...[
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _RoundButton(
                    mark: const _WhatsAppMark(),
                    onTap: _askWhatsApp,
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _RoundButton(
                    icon: Icons.file_download_outlined,
                    onTap: _openSheet,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (widget.selfPunch)
          const SizedBox(
            height: 240,
            child: Center(child: PunchDial(maxSize: 200)),
          ),
        if (!_loading && _error == null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: _FloorSummary(
              inCount: inCount,
              outCount: outCount,
              absent: _absentCount,
              away: awayCount,
              late: lateCount,
              share: share,
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: AlphaColors.panel,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AlphaColors.line),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in [
                      (_PunchList.all, 'All', _rows.length),
                      (_PunchList.punchedIn, 'In', inCount),
                      (_PunchList.punchedOut, 'Out', outCount),
                      (_PunchList.absent, 'Absent', _absentCount),
                    ])
                      _CountChip(
                        label: item.$2,
                        count: item.$3,
                        selected: _list == item.$1,
                        onTap: () => setState(() => _list = item.$1),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (widget.managing)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: TextField(
                style: AlphaType.body(14),
                decoration: const InputDecoration(
                  hintText: 'Search by person',
                  prefixIcon: Icon(Icons.search, size: 18),
                  isDense: true,
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
        ],
        Expanded(
          child: RefreshIndicator(
            color: AlphaColors.black,
            backgroundColor: AlphaColors.white,
            onRefresh: _load,
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AlphaColors.white),
                  )
                : LayoutBuilder(
                    builder: (context, space) {
                      final columns = space.maxWidth >= 900 ? 2 : 1;
                      final gap = 12.0;
                      final side = 20.0;
                      final cardWidth = columns == 1
                          ? space.maxWidth - side * 2
                          : (space.maxWidth - side * 2 - gap) / 2;
                      return ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(side, 14, side, 96),
                        children: [
                          if (_error != null)
                            Text(
                              _error!,
                              style: AlphaType.body(
                                14,
                                color: AlphaColors.mist,
                              ),
                            )
                          else if (_visible.isEmpty)
                            _EmptyFloor(filtered: _narrowed)
                          else
                            Wrap(
                              spacing: gap,
                              runSpacing: gap,
                              children: [
                                for (final row in _visible)
                                  SizedBox(
                                    width: cardWidth,
                                    child: _PunchCard(
                                      row: row,
                                      busy: _busyId == row.employeeId,
                                      onTap: widget.managing && punchHoldOnTap()
                                          ? () => _hold(row)
                                          : row.leftPending
                                          ? () => _showLeftOpen(row)
                                          : null,
                                      onHold: widget.managing
                                          ? () => _hold(row)
                                          : null,
                                      onPunchIn: _teamPunch(row),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

/// Who is in, out and away today.
class _FloorSummary extends StatelessWidget {
  const _FloorSummary({
    required this.inCount,
    required this.outCount,
    required this.absent,
    required this.away,
    required this.late,
    required this.share,
  });

  final int inCount;
  final int outCount;
  final int absent;
  final int away;
  final int late;
  final double share;

  @override
  Widget build(BuildContext context) {
    final bits = <String>[
      if (late > 0) '$late late',
      if (away > 0) '$away away',
      if (absent > 0) '$absent absent',
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 18, 12),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 42,
            height: 42,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: share),
              duration: AlphaMotion.rise,
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => CircularProgressIndicator(
                value: value,
                strokeWidth: 3.5,
                color: AlphaColors.white,
                backgroundColor: AlphaColors.ghost,
                strokeCap: StrokeCap.round,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  inCount == 0
                      ? 'Nobody is punched in'
                      : inCount == 1
                      ? '1 person in'
                      : '$inCount people in',
                  style: AlphaType.body(14, weight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  bits.isEmpty
                      ? '$outCount out for the day'
                      : bits.join('  ·  '),
                  style: AlphaType.body(12, color: AlphaColors.mute),
                ),
              ],
            ),
          ),
          Text('${(share * 100).round()}%', style: AlphaType.figures(18)),
        ],
      ),
    );
  }
}

class _EmptyFloor extends StatelessWidget {
  const _EmptyFloor({required this.filtered});

  final bool filtered;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AlphaColors.ink,
              border: Border.all(color: AlphaColors.line),
            ),
            child: Icon(
              filtered ? Icons.filter_alt_off_outlined : Icons.groups_outlined,
              color: AlphaColors.mist,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            filtered ? 'Nobody here.' : 'No one on the floor.',
            style: AlphaType.display(26),
          ),
          const SizedBox(height: 6),
          Text(
            filtered
                ? 'Try another filter.'
                : 'People show up here once they punch in.',
            textAlign: TextAlign.center,
            style: AlphaType.body(13, color: AlphaColors.mute),
          ),
        ],
      ),
    );
  }
}

enum _ShareList { late, absent, onTime }

class _ShareChoice extends StatelessWidget {
  const _ShareChoice();

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 22, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                'SEND ON WHATSAPP',
                style: AlphaType.mark(12, tracking: 1.4),
              ),
            ),
            const SizedBox(height: 8),
            _ShareOption(label: 'Late', value: _ShareList.late),
            _ShareOption(label: 'Absent', value: _ShareList.absent),
            _ShareOption(label: 'On time', value: _ShareList.onTime),
          ],
        ),
      ),
    );
  }
}

class _ShareOption extends StatelessWidget {
  const _ShareOption({required this.label, required this.value});

  final String label;
  final _ShareList value;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.of(context).pop(value),
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Text(label, style: AlphaType.body(16, weight: FontWeight.w700)),
      ),
    );
  }
}

class _WhatsAppMark extends StatelessWidget {
  const _WhatsAppMark();

  static const _svg = '''
<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">
  <path fill="#FFFFFF" d="M12.04 2C6.58 2 2.15 6.4 2.15 11.83c0 1.74.46 3.44 1.34 4.94L2 22l5.39-1.41a9.9 9.9 0 0 0 4.74 1.21c5.46 0 9.89-4.4 9.89-9.83C22.02 6.4 17.5 2 12.04 2zm5.76 13.89c-.24.68-1.4 1.25-1.93 1.33-.49.07-1.1.1-1.78-.11-.41-.13-.94-.31-1.62-.6-2.85-1.23-4.71-4.1-4.85-4.29-.14-.19-1.16-1.54-1.16-2.94s.73-2.08 1-2.37c.24-.27.64-.39.85-.39h.6c.19.01.45-.07.7.54.26.64.87 2.2.95 2.36.08.16.13.35.03.56-.1.21-.15.34-.3.52-.15.18-.31.4-.44.54-.15.15-.3.31-.13.61.17.3.76 1.25 1.63 2.03 1.12 1 2.06 1.31 2.36 1.46.3.15.47.12.65-.07.18-.2.76-.88.96-1.18.2-.3.4-.25.67-.15.27.1 1.72.81 2.01.96.3.15.49.22.56.34.07.12.07.7-.17 1.38z"/>
</svg>
''';

  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(_svg, width: 20, height: 20);
  }
}

class _RefreshPunch extends StatefulWidget {
  const _RefreshPunch({required this.onRefresh});

  final Future<void> Function() onRefresh;

  @override
  State<_RefreshPunch> createState() => _RefreshPunchState();
}

class _RefreshPunchState extends State<_RefreshPunch> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Refresh',
      child: _RoundButton(
        icon: _busy ? null : Icons.refresh,
        mark: _busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: AlphaColors.white,
                ),
              )
            : null,
        onTap: _busy
            ? () {}
            : () async {
                setState(() => _busy = true);
                try {
                  await widget.onRefresh();
                } finally {
                  if (mounted) setState(() => _busy = false);
                }
              },
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.onTap, this.icon, this.mark});

  final IconData? icon;
  final Widget? mark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.panel,
      shape: const CircleBorder(side: BorderSide(color: AlphaColors.line)),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: mark ?? Icon(icon!, size: 20, color: AlphaColors.white),
          ),
        ),
      ),
    );
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: AlphaMotion.press,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AlphaColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: AlphaType.body(
                13,
                color: selected ? AlphaColors.black : AlphaColors.mist,
                weight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '$count',
              style: AlphaType.figures(12, color: AlphaColors.mute),
            ),
          ],
        ),
      ),
    );
  }
}

class _PunchCard extends StatelessWidget {
  const _PunchCard({
    required this.row,
    required this.busy,
    this.onTap,
    this.onHold,
    this.onPunchIn,
  });

  final _PersonDay row;
  final bool busy;
  final VoidCallback? onTap;
  final VoidCallback? onHold;
  final VoidCallback? onPunchIn;

  Color get _statusDot {
    if (row.mockLocation || row.late || row.leftPending) {
      return AlphaColors.warning;
    }
    if (row.punchedIn) return AlphaColors.white;
    if (row.away) return _coverGreen;
    if (row.punchedOut) return AlphaColors.mist;
    return AlphaColors.ghost;
  }

  String get _statusLabel {
    if (row.mockLocation) return 'Mock';
    if (row.leftPending) return 'Pending';
    if (row.late) return 'Late';
    if (row.punchedIn) return 'In';
    if (row.away) return _coverLabel(row.cover) ?? 'Away';
    if (row.punchedOut) return 'Out';
    if (row.blocked) return 'Blocked';
    return 'Absent';
  }

  @override
  Widget build(BuildContext context) {
    final lateBy = row.late && row.shifts.isNotEmpty
        ? _lateByLabel(row.shifts.first.start)
        : null;
    final alert = row.mockLocation || row.leftPending || row.late;
    final byLead = row.shifts.any((shift) => _byTeamLead(shift.note));
    return Container(
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: alert
              ? AlphaColors.warning.withValues(alpha: 0.7)
              : AlphaColors.line,
          width: alert ? 1.5 : 1,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: punchHoldOnTap() ? null : onHold,
          onSecondaryTap: _desktop ? onHold : null,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Stack(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AlphaColors.ink,
                            border: Border.all(color: AlphaColors.line),
                          ),
                          child: Text(
                            initialsOf(row.name),
                            style: AlphaType.mark(12, tracking: 0.6),
                          ),
                        ),
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: Container(
                            width: 11,
                            height: 11,
                            decoration: BoxDecoration(
                              color: _statusDot,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AlphaColors.panel,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            row.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AlphaType.body(16, weight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [
                              _statusLabel,
                              ?lateBy,
                              if (byLead) 'By team lead',
                              if (row.blocked) 'Blocked',
                              if (row.deviceLocked) 'Device set',
                            ].join('  ·  '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AlphaType.body(12, color: AlphaColors.mute),
                          ),
                        ],
                      ),
                    ),
                    if (alert || byLead || row.blocked)
                      Wrap(
                        spacing: 6,
                        children: [
                          if (byLead) const _StatusPill(label: 'LEAD'),
                          if (row.mockLocation)
                            const _StatusPill(label: 'MOCK', hot: true),
                          if (row.leftPending)
                            const _StatusPill(label: 'PENDING', hot: true),
                          if (row.late)
                            const _StatusPill(label: 'LATE', hot: true),
                        ],
                      ),
                  ],
                ),
                if (busy) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Sending…',
                    style: AlphaType.body(13, color: AlphaColors.mist),
                  ),
                ] else if (row.shifts.isEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    _coverLabel(row.cover) ?? 'No punch yet',
                    style: AlphaType.body(
                      14,
                      color: row.cover == null ? AlphaColors.mute : _coverGreen,
                      weight: row.cover == null
                          ? FontWeight.w500
                          : FontWeight.w700,
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    decoration: BoxDecoration(
                      color: AlphaColors.ink,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AlphaColors.line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_coverLabel(row.cover) != null) ...[
                          Text(
                            _coverLabel(row.cover)!,
                            style: AlphaType.body(
                              12,
                              color: _coverGreen,
                              weight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        for (var i = 0; i < row.shifts.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
                          Row(
                            children: [
                              _TimeCell(
                                label: 'IN',
                                value: formatHm(row.shifts[i].start),
                                warn: row.late && i == 0,
                              ),
                              const SizedBox(width: 18),
                              _TimeCell(
                                label: 'OUT',
                                value: row.shifts[i].end == null
                                    ? 'Still in'
                                    : formatHm(row.shifts[i].end!),
                                live: row.shifts[i].end == null,
                              ),
                            ],
                          ),
                          if (_punchedBy(row.shifts[i].note) != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              _punchedBy(row.shifts[i].note)!,
                              style: AlphaType.body(
                                12,
                                color: AlphaColors.mute,
                                weight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ],
                if (row.leftPending) ...[
                  const SizedBox(height: 10),
                  Text(
                    punchHoldOnTap() && onHold != null
                        ? 'Tap for details'
                        : 'Tap to see ${row.leftOpen.length == 1 ? '1 open task' : '${row.leftOpen.length} open tasks'}',
                    style: AlphaType.body(12, color: AlphaColors.mist),
                  ),
                ],
                if (onPunchIn != null) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Material(
                      color: AlphaColors.white,
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        onTap: busy ? null : onPunchIn,
                        borderRadius: BorderRadius.circular(999),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          child: Text(
                            'PUNCH IN',
                            style: AlphaType.mark(
                              11,
                              color: AlphaColors.black,
                              tracking: 1.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TimeCell extends StatelessWidget {
  const _TimeCell({
    required this.label,
    required this.value,
    this.warn = false,
    this.live = false,
  });

  final String label;
  final String value;
  final bool warn;
  final bool live;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AlphaType.mark(9, color: AlphaColors.mute, tracking: 1.2),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: AlphaType.figures(
            16,
            color: warn
                ? AlphaColors.warning
                : live
                ? AlphaColors.white
                : AlphaColors.white,
          ),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, this.hot = false});

  final String label;
  final bool hot;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: hot ? AlphaColors.warning : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: hot ? AlphaColors.warning : AlphaColors.white,
        ),
      ),
      child: Text(
        label,
        style: AlphaType.mark(
          9,
          tracking: 1.1,
          color: hot ? AlphaColors.white : AlphaColors.white,
        ),
      ),
    );
  }
}

String _lateByLabel(DateTime start) {
  final minutes = start.difference(AppConst.onTimeUntil(start)).inMinutes;
  if (minutes < 1) return 'Just late';
  if (minutes < 60) return '$minutes m late';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (rest == 0) return '${hours}h late';
  return '${hours}h ${rest}m late';
}

const _coverGreen = Color(0xFF3DDC84);

String? _punchedBy(String note) {
  return switch (note.trim().toLowerCase()) {
    'punched in by team lead' => 'Punched in by team lead',
    'punched in by admin' => 'Punched in by admin',
    'late approval' => 'Late approval',
    _ => null,
  };
}

bool _lateApproval(String note) => note.trim().toLowerCase() == 'late approval';

bool _byTeamLead(String note) =>
    note.trim().toLowerCase() == 'punched in by team lead';

String? _coverLabel(String? cover) {
  return switch (cover) {
    'leave' => 'On leave',
    'wfh' => 'Work from home',
    _ => null,
  };
}

enum _HoldAction {
  punchIn,
  late,
  leave,
  wfh,
  block,
  unblock,
  allowDevice,
  unrestrict,
}

class _HoldDialog extends StatefulWidget {
  const _HoldDialog({required this.row, required this.openTasks});

  final _PersonDay row;
  final List<_LeftOpen> openTasks;

  @override
  State<_HoldDialog> createState() => _HoldDialogState();
}

class _HoldDialogState extends State<_HoldDialog> {
  PunchMonthSummary? _month;
  LeaveBalance? _leave;
  bool _loading = true;
  String? _error;

  _PersonDay get row => widget.row;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month);
    final end = DateTime(now.year, now.month + 1);
    final id = row.employeeId.trim().toUpperCase();
    final marks = await OfficeDirectory.punches(start, end);
    final statuses = await OfficeDirectory.statuses(start, end);
    final balances = await LeaveDirectory.storedBalances();
    if (!mounted) return;
    if (marks == null) {
      setState(() {
        _loading = false;
        _error = 'This month was not loaded.';
      });
      return;
    }
    LeaveBalance? leave;
    if (balances != null) {
      for (final item in balances) {
        if (item.employeeId == id) {
          leave = item;
          break;
        }
      }
    }
    setState(() {
      _loading = false;
      _error = null;
      _leave = leave;
      _month = punchMonthOf(
        month: start,
        now: now,
        marks: [
          for (final mark in marks)
            if (mark.employeeId.trim().toUpperCase() == id) mark,
        ],
        statuses: [
          for (final status in statuses)
            if (status.employeeId.trim().toUpperCase() == id) status,
        ],
      );
    });
  }

  String get _todayLabel {
    if (row.mockLocation) return 'Mock location';
    if (row.leftPending) return 'Left with open tasks';
    if (row.late) return 'Late';
    if (row.punchedIn) return 'Punched in';
    if (row.away) return _coverLabel(row.cover) ?? 'Away';
    if (row.punchedOut) return 'Punched out';
    if (row.blocked) return 'Blocked';
    return 'Absent';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final lateBy = row.late && row.shifts.isNotEmpty
        ? _lateByLabel(row.shifts.first.start)
        : null;
    final todayWorked = OfficeDirectory.worked(row.shifts, now);
    final actions = <Widget>[
      if (row.absent && !row.away)
        _HoldChip(
          label: 'Punch in',
          filled: true,
          onTap: () => Navigator.of(context).pop(_HoldAction.punchIn),
        ),
      if (row.absent)
        _HoldChip(
          label: 'Late approval',
          filled: true,
          onTap: () => Navigator.of(context).pop(_HoldAction.late),
        ),
      if (row.punchedOut && !row.away)
        _HoldChip(
          label: 'Start day',
          filled: true,
          onTap: () => Navigator.of(context).pop(_HoldAction.punchIn),
        ),
      if (row.shifts.isEmpty) ...[
        _HoldChip(
          label: 'On leave',
          onTap: () => Navigator.of(context).pop(_HoldAction.leave),
        ),
        _HoldChip(
          label: 'Work from home',
          onTap: () => Navigator.of(context).pop(_HoldAction.wfh),
        ),
      ],
      _HoldChip(
        label: row.blocked ? 'Unblock' : 'Block',
        onTap: () =>
            Navigator.of(context)
                .pop(row.blocked ? _HoldAction.unblock : _HoldAction.block),
      ),
      _HoldChip(
        label: 'New device',
        onTap: () => Navigator.of(context).pop(_HoldAction.allowDevice),
      ),
      if (row.mockLocation)
        _HoldChip(
          label: 'Unrestrict',
          onTap: () => Navigator.of(context).pop(_HoldAction.unrestrict),
        ),
    ];
    final month = _month;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 18, 14, 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AlphaColors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    initialsOf(row.name),
                    style: AlphaType.mark(
                      12,
                      tracking: 0.6,
                      color: AlphaColors.black,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AlphaDisplayText(
                        row.name,
                        size: 30,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        [
                          row.employeeId,
                          if (row.department.trim().isNotEmpty) row.department,
                        ].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(13, color: AlphaColors.mute),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: AlphaColors.white),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Divider(height: 1, color: AlphaColors.line),
            const SizedBox(height: 16),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(right: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TODAY',
                      style: AlphaType.mark(
                        10,
                        color: AlphaColors.mute,
                        tracking: 1.6,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _HoldPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _todayLabel,
                            style: AlphaType.body(
                              16,
                              weight: FontWeight.w700,
                              color: row.late || row.mockLocation
                                  ? AlphaColors.warning
                                  : AlphaColors.white,
                            ),
                          ),
                          if (lateBy != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              lateBy,
                              style: AlphaType.body(
                                13,
                                color: AlphaColors.warning,
                              ),
                            ),
                          ],
                          if (row.shifts.isEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              _coverLabel(row.cover) ?? 'No punch yet',
                              style: AlphaType.body(
                                13,
                                color: row.cover == null
                                    ? AlphaColors.mute
                                    : _coverGreen,
                              ),
                            ),
                          ] else ...[
                            const SizedBox(height: 12),
                            for (var i = 0; i < row.shifts.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              Row(
                                children: [
                                  _TimeCell(
                                    label: 'IN',
                                    value: formatHm(row.shifts[i].start),
                                    warn: row.late && i == 0,
                                  ),
                                  const SizedBox(width: 18),
                                  _TimeCell(
                                    label: 'OUT',
                                    value: row.shifts[i].end == null
                                        ? 'Still in'
                                        : formatHm(row.shifts[i].end!),
                                    live: row.shifts[i].end == null,
                                  ),
                                ],
                              ),
                              if (_punchedBy(row.shifts[i].note) != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  _punchedBy(row.shifts[i].note)!,
                                  style: AlphaType.body(
                                    12,
                                    color: AlphaColors.mute,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ],
                            const SizedBox(height: 10),
                            Text(
                              'Worked ${formatHours(todayWorked)}',
                              style: AlphaType.body(
                                13,
                                color: AlphaColors.mist,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'THIS MONTH  ·  ${monthShort(now)} ${now.year}',
                      style: AlphaType.mark(
                        10,
                        color: AlphaColors.mute,
                        tracking: 1.6,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 18),
                        child: Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.6,
                              color: AlphaColors.white,
                            ),
                          ),
                        ),
                      )
                    else if (_error != null)
                      Text(
                        _error!,
                        style: AlphaType.body(13, color: AlphaColors.mist),
                      )
                    else if (month != null) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _MonthStat(
                            label: 'Present',
                            value: '${month.present}',
                          ),
                          _MonthStat(
                            label: 'Late',
                            value: '${month.late}',
                            hot: month.late > 0,
                          ),
                          _MonthStat(
                            label: 'Absent',
                            value: '${month.absent}',
                            hot: month.absent > 0,
                          ),
                          _MonthStat(label: 'Leave', value: '${month.leave}'),
                          _MonthStat(label: 'WFH', value: '${month.wfh}'),
                          _MonthStat(
                            label: 'Hours',
                            value: formatHours(month.worked),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _MonthStrip(days: month.days),
                      if (month.lateDays.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Text(
                          'LATE DAYS',
                          style: AlphaType.mark(
                            10,
                            color: AlphaColors.mute,
                            tracking: 1.6,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final day in month.lateDays)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              [
                                '${day.day.day} ${monthShort(day.day)}',
                                if (day.firstIn != null) formatHm(day.firstIn!),
                                if (day.firstIn != null)
                                  _lateByLabel(day.firstIn!),
                              ].join('  ·  '),
                              style: AlphaType.body(
                                13,
                                color: AlphaColors.warning,
                              ),
                            ),
                          ),
                      ],
                    ],
                    if (_leave != null) ...[
                      const SizedBox(height: 18),
                      Text(
                        'LEAVE LEFT',
                        style: AlphaType.mark(
                          10,
                          color: AlphaColors.mute,
                          tracking: 1.6,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _MonthStat(
                            label: 'Casual',
                            value:
                                '${_leave!.casualLeft} / ${_leave!.casualTotal}',
                          ),
                          _MonthStat(
                            label: 'Medical',
                            value:
                                '${_leave!.medicalLeft} / ${_leave!.medicalTotal}',
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 18),
                    Text(
                      'ACCOUNT',
                      style: AlphaType.mark(
                        10,
                        color: AlphaColors.mute,
                        tracking: 1.6,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _HoldPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _AccountLine(
                            label: 'Department',
                            value: row.department.trim().isEmpty
                                ? 'Not set'
                                : row.department,
                          ),
                          _AccountLine(
                            label: 'Sign in',
                            value: row.blocked ? 'Blocked' : 'Open',
                            hot: row.blocked,
                          ),
                          _AccountLine(
                            label: 'Device',
                            value: row.deviceLocked
                                ? 'Locked to one device'
                                : 'Not locked',
                          ),
                          _AccountLine(
                            label: 'Location',
                            value: row.mockLocation
                                ? 'Mock location'
                                : 'Normal',
                            hot: row.mockLocation,
                          ),
                        ],
                      ),
                    ),
                    if (widget.openTasks.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      Text(
                        'OPEN TASKS TODAY',
                        style: AlphaType.mark(
                          10,
                          color: AlphaColors.mute,
                          tracking: 1.6,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _HoldPanel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < widget.openTasks.length; i++) ...[
                              if (i > 0) const SizedBox(height: 12),
                              Text(
                                widget.openTasks[i].title,
                                style: AlphaType.body(
                                  14,
                                  weight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                widget.openTasks[i].reason == null ||
                                        widget.openTasks[i].reason!
                                            .trim()
                                            .isEmpty
                                    ? 'No reason given.'
                                    : widget.openTasks[i].reason!,
                                style: AlphaType.body(
                                  13,
                                  color: AlphaColors.mist,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Text(
                      'ACTIONS',
                      style: AlphaType.mark(
                        10,
                        color: AlphaColors.mute,
                        tracking: 1.6,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: actions),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HoldPanel extends StatelessWidget {
  const _HoldPanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AlphaColors.line),
      ),
      child: child,
    );
  }
}

class _MonthStat extends StatelessWidget {
  const _MonthStat({
    required this.label,
    required this.value,
    this.hot = false,
  });

  final String label;
  final String value;
  final bool hot;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 92,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: hot
              ? AlphaColors.warning.withValues(alpha: 0.7)
              : AlphaColors.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: AlphaType.mark(9, color: AlphaColors.mute, tracking: 1.1),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: AlphaType.figures(
              16,
              color: hot ? AlphaColors.warning : AlphaColors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthStrip extends StatelessWidget {
  const _MonthStrip({required this.days});

  final List<PunchMonthDay> days;

  Color _color(PunchMonthMark? mark) {
    return switch (mark) {
      PunchMonthMark.present => _coverGreen,
      PunchMonthMark.late => AlphaColors.warning,
      PunchMonthMark.absent => AlphaColors.warning,
      PunchMonthMark.leave => _coverGreen,
      PunchMonthMark.wfh => _coverGreen,
      null => AlphaColors.ghost,
    };
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final day in days)
          Tooltip(
            message: [
              '${day.day.day} ${monthShort(day.day)}',
              switch (day.mark) {
                PunchMonthMark.present => 'Present',
                PunchMonthMark.late => 'Late',
                PunchMonthMark.absent => 'Absent',
                PunchMonthMark.leave => 'Leave',
                PunchMonthMark.wfh => 'Work from home',
                null => 'No mark',
              },
            ].join('  ·  '),
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AlphaColors.ink,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AlphaColors.line),
              ),
              child: Text(
                '${day.day.day}',
                style: AlphaType.figures(11, color: _color(day.mark)),
              ),
            ),
          ),
      ],
    );
  }
}

class _AccountLine extends StatelessWidget {
  const _AccountLine({
    required this.label,
    required this.value,
    this.hot = false,
  });

  final String label;
  final String value;
  final bool hot;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: AlphaType.body(13, color: AlphaColors.mute),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: AlphaType.body(
                13,
                weight: FontWeight.w700,
                color: hot ? AlphaColors.warning : AlphaColors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HoldChip extends StatelessWidget {
  const _HoldChip({
    required this.label,
    required this.onTap,
    this.filled = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? AlphaColors.white : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(color: filled ? AlphaColors.white : AlphaColors.line),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text(
            label,
            style: AlphaType.body(
              13,
              color: filled ? AlphaColors.black : AlphaColors.white,
              weight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
