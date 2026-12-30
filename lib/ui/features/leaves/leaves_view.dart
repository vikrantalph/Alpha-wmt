import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../data/firestore/activity_log.dart';
import '../../../data/firestore/leave_directory.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../core/widgets/motion.dart';
import '../../core/widgets/sheets.dart';
import '../chat/chat_message.dart' show ChatAvatar;

/// Opens the leaves screen on its own page, with a back button.
Future<void> openLeaves(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (context) => const Scaffold(
        backgroundColor: AlphaColors.black,
        body: SafeArea(child: LeavesView(showBack: true)),
      ),
    ),
  );
}

extension on LeaveType {
  IconData get icon => switch (this) {
    LeaveType.leave => Icons.beach_access_outlined,
    LeaveType.casual => Icons.beach_access_outlined,
    LeaveType.medical => Icons.medical_services_outlined,
    LeaveType.wfh => Icons.home_work_outlined,
    LeaveType.unpaid => Icons.money_off_outlined,
    LeaveType.maternity => Icons.child_friendly_outlined,
  };

  String get hint => switch (this) {
    LeaveType.leave => 'Paid day off',
    LeaveType.casual => '${LeaveDirectory.casualAllowance} days',
    LeaveType.medical => '${LeaveDirectory.medicalAllowance} days',
    LeaveType.wfh => 'Work away from the studio',
    LeaveType.unpaid => 'Day off without pay',
    LeaveType.maternity =>
      '${LeaveDirectory.maternityDays} days from the first day',
  };
}

enum _Filter { pending, approved, rejected, all }

/// Employees apply for leave and follow their requests.
/// Admins see every request and approve or reject it.
class LeavesView extends StatefulWidget {
  const LeavesView({super.key, this.showBack = false, this.embedded = false});

  final bool showBack;

  /// Shown inside another screen that already has a title.
  final bool embedded;

  @override
  State<LeavesView> createState() => _LeavesViewState();
}

class _LeavesViewState extends State<LeavesView> with ReloadOnRefresh {
  List<LeaveRequest> _items = const [];
  LeaveBalance? _myBalance;
  Map<String, LeaveBalance> _balances = const {};
  _Filter _filter = _Filter.pending;
  bool _loading = true;
  String? _error;
  String? _busyId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  bool get _admin => SessionScope.of(context).isAdmin;

  String get _me {
    final account = SessionScope.of(context).account;
    if (account == null) return '';
    return account.name.trim().isEmpty
        ? account.employeeId
        : account.name.trim();
  }

  @override
  Future<void> reloadView() => _load();

  Future<void> _load() async {
    final session = SessionScope.of(context);
    final items = session.isAdmin
        ? await LeaveDirectory.everyone()
        : await LeaveDirectory.mine(session.account?.employeeId ?? '');
    LeaveBalance? mine;
    Map<String, LeaveBalance> balances = const {};
    if (session.isAdmin) {
      if (items != null) {
        balances = await LeaveDirectory.syncBalances(items);
      }
      if (balances.isEmpty) {
        final stored = await LeaveDirectory.storedBalances();
        balances = {
          for (final balance in stored ?? const <LeaveBalance>[])
            balance.employeeId: balance,
        };
      }
    } else {
      mine = await LeaveDirectory.syncPerson(
        session.account?.employeeId ?? '',
        knownRequests: items,
      );
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = items == null ? 'Leaves were not loaded.' : null;
      _items = items ?? const [];
      _balances = balances;
      _myBalance = mine;
    });
  }

  bool _matches(LeaveRequest item, _Filter filter) {
    return switch (filter) {
      _Filter.pending => item.status == LeaveStatus.pending,
      _Filter.approved => item.status == LeaveStatus.approved,
      _Filter.rejected =>
        item.status == LeaveStatus.rejected ||
            item.status == LeaveStatus.cancelled,
      _Filter.all => true,
    };
  }

  void _note(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(message, style: AlphaType.body(14)),
      ),
    );
  }

  Future<void> _apply() async {
    final sent = await showStudioSheet<bool>(
      context,
      builder: (context) => _ApplySheet(existing: _items),
    );
    if (sent == true) {
      _note('Sent for approval.');
      await _load();
    }
  }

  Future<void> _act(
    LeaveRequest item,
    Future<String?> Function() work,
    String done,
  ) async {
    if (_busyId != null) return;
    setState(() => _busyId = item.id);
    final failure = await work();
    if (!mounted) return;
    setState(() => _busyId = null);
    if (failure != null) {
      _note(failure);
      return;
    }
    final account = SessionScope.of(context).account;
    if (account != null) {
      unawaited(
        ActivityLog.record(
          kind: ActivityKind.leave,
          text: '$done ${_span(item.from, item.to)}.',
          actorId: account.employeeId,
          actorName: _me,
          targetId: item.employeeId,
          targetName: item.name,
        ),
      );
    }
    await _load();
  }

  void _approve(LeaveRequest item) => _act(
    item,
    () => LeaveDirectory.approve(item, by: _me),
    "$_me approved ${item.name}'s ${item.type.label.toLowerCase()},",
  );

  void _reject(LeaveRequest item) => _act(
    item,
    () => LeaveDirectory.reject(item, by: _me),
    "$_me rejected ${item.name}'s ${item.type.label.toLowerCase()},",
  );

  Future<void> _cancel(LeaveRequest item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AlphaColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AlphaColors.line),
        ),
        title: Text(
          'Cancel this request?',
          style: AlphaType.body(18, weight: FontWeight.w800),
        ),
        content: Text(
          item.status == LeaveStatus.approved
              ? 'These days come off attendance and punch in opens again.'
              : 'The request is withdrawn.',
          style: AlphaType.body(14, color: AlphaColors.mist),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(
              'KEEP',
              style: AlphaType.mark(12, color: AlphaColors.mist, tracking: 1.2),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              'CANCEL REQUEST',
              style: AlphaType.mark(
                12,
                color: AlphaColors.warning,
                tracking: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _act(
      item,
      () => LeaveDirectory.cancel(item, by: _me),
      _admin
          ? "$_me cancelled ${item.name}'s ${item.type.label.toLowerCase()},"
          : '$_me cancelled their ${item.type.label.toLowerCase()},',
    );
  }

  bool _canCancel(LeaveRequest item) {
    if (item.status == LeaveStatus.pending) return true;
    if (item.status != LeaveStatus.approved) return false;
    if (_admin) return !dateOnly(item.to).isBefore(_today);
    return dateOnly(item.from).isAfter(_today);
  }

  DateTime get _today => dateOnly(DateTime.now());

  Widget _card(LeaveRequest item, {required bool admin}) {
    final pending = item.status == LeaveStatus.pending;
    final balance = admin
        ? _balances[item.employeeId.trim().toUpperCase()]
        : _myBalance;
    String? left;
    if (pending && balance != null) {
      if (LeaveDirectory.isMedical(item.type)) {
        left =
            'Medical leave left: ${balance.medicalLeft} / ${balance.medicalTotal}';
      } else if (LeaveDirectory.isCasual(item.type)) {
        left =
            'Casual leave left: ${balance.casualLeft} / ${balance.casualTotal}';
      }
    }
    return _RequestCard(
      item: item,
      showName: admin,
      leftLabel: left,
      busy: _busyId == item.id,
      onApprove: admin && pending ? () => _approve(item) : null,
      onReject: admin && pending ? () => _reject(item) : null,
      onCancel: _canCancel(item) ? () => _cancel(item) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final admin = _admin;
    final list = RefreshIndicator(
      color: AlphaColors.black,
      backgroundColor: AlphaColors.white,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          widget.embedded ? 0 : 20,
          widget.embedded ? 0 : 8,
          widget.embedded ? 0 : 20,
          40,
        ),
        children: [
          if (!widget.embedded) _header(admin),
          if (_loading)
            const Padding(
              padding: EdgeInsets.only(top: 60),
              child: Center(
                child: CircularProgressIndicator(color: AlphaColors.white),
              ),
            )
          else if (_error != null) ...[
            if (!admin && _myBalance != null) ...[
              _BalanceCard(balance: _myBalance!),
              const SizedBox(height: 16),
            ],
            _Notice(
              icon: Icons.cloud_off_outlined,
              title: _error!,
              detail: 'Pull down to try again.',
            ),
          ] else if (admin)
            ..._adminBody()
          else
            ..._employeeBody(),
        ],
      ),
    );
    if (!admin) return list;
    return Column(
      children: [
        Expanded(child: list),
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.embedded ? 0 : 20,
            8,
            widget.embedded ? 0 : 20,
            12,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Material(
              color: AlphaColors.white,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                onTap: () => showStudioSheet<void>(
                  context,
                  builder: (context) => const _LeftLeavesSheet(),
                ),
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'CHECK LEFT LEAVES',
                    textAlign: TextAlign.center,
                    style: AlphaType.mark(
                      12,
                      color: AlphaColors.black,
                      tracking: 1.4,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _header(bool admin) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (widget.showBack) ...[
            _RoundIcon(
              icon: Icons.arrow_back,
              onTap: () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  admin ? 'STUDIO' : 'TIME OFF',
                  style: AlphaType.mark(
                    11,
                    color: AlphaColors.mist,
                    tracking: 2,
                  ),
                ),
                Text('Leaves', style: AlphaType.display(48)),
              ],
            ),
          ),
          if (!admin)
            _RoundIcon(
              icon: Icons.add,
              bright: true,
              tooltip: 'Apply for time off',
              onTap: _loading ? null : _apply,
            ),
        ],
      ),
    );
  }

  List<Widget> _employeeBody() {
    final today = _today;
    final pending = [
      for (final item in _items)
        if (item.status == LeaveStatus.pending) item,
    ];
    final upcoming = [
      for (final item in _items)
        if (item.status == LeaveStatus.approved &&
            !dateOnly(item.to).isBefore(today))
          item,
    ]..sort((a, b) => a.from.compareTo(b.from));
    final history = [
      for (final item in _items)
        if (!pending.contains(item) && !upcoming.contains(item)) item,
    ];
    return [
      if (_myBalance != null) ...[
        RiseIn(child: _BalanceCard(balance: _myBalance!)),
        const SizedBox(height: 12),
      ],
      RiseIn(
        child: _Overview(
          items: _items,
          next: upcoming.isEmpty ? null : upcoming.first,
        ),
      ),
      const SizedBox(height: 22),
      if (_items.isEmpty)
        _Notice(
          icon: Icons.event_available_outlined,
          title: 'No time off yet',
          detail: 'Leave, work from home, unpaid or maternity leave.',
          action: 'APPLY',
          onAction: _apply,
        ),
      if (pending.isNotEmpty)
        _Section(
          label: 'Waiting for approval',
          count: pending.length,
          children: [for (final item in pending) _card(item, admin: false)],
        ),
      if (upcoming.isNotEmpty)
        _Section(
          label: 'Coming up',
          count: upcoming.length,
          children: [for (final item in upcoming) _card(item, admin: false)],
        ),
      if (history.isNotEmpty)
        _Section(
          label: 'History',
          count: history.length,
          children: [for (final item in history) _card(item, admin: false)],
        ),
    ];
  }

  List<Widget> _adminBody() {
    final today = _today;
    final away = [
      for (final item in _items)
        if (item.status == LeaveStatus.approved &&
            !today.isBefore(dateOnly(item.from)) &&
            !today.isAfter(dateOnly(item.to)))
          item,
    ];
    final visible = [
      for (final item in _items)
        if (_matches(item, _filter)) item,
    ];
    return [
      if (away.isNotEmpty) ...[
        _AwayToday(items: away),
        const SizedBox(height: 18),
      ],
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final filter in _Filter.values) ...[
              _Pill(
                label: switch (filter) {
                  _Filter.pending => 'Pending',
                  _Filter.approved => 'Approved',
                  _Filter.rejected => 'Declined',
                  _Filter.all => 'All',
                },
                count: _items.where((item) => _matches(item, filter)).length,
                selected: _filter == filter,
                onTap: () => setState(() => _filter = filter),
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
      const SizedBox(height: 16),
      if (visible.isEmpty)
        _Notice(
          icon: _filter == _Filter.pending
              ? Icons.task_alt
              : Icons.inbox_outlined,
          title: _filter == _Filter.pending ? 'All caught up' : 'Nothing here',
          detail: _filter == _Filter.pending
              ? 'New requests show here for approval.'
              : 'Requests in this list show here.',
        )
      else
        for (var index = 0; index < visible.length; index++)
          RiseIn(
            delay: Duration(milliseconds: 30 * (index % 12)),
            child: _card(visible[index], admin: true),
          ),
    ];
  }
}

String _day(DateTime day) {
  final label =
      '${weekdayShort(day).substring(0, 1)}${weekdayShort(day).substring(1).toLowerCase()} ${day.day} ${_month(day)}';
  return day.year == DateTime.now().year ? label : '$label ${day.year}';
}

String _month(DateTime day) {
  final short = monthShort(day);
  return '${short.substring(0, 1)}${short.substring(1).toLowerCase()}';
}

String _span(DateTime from, DateTime to) {
  if (isSameDay(from, to)) return _day(from);
  return '${_day(from)} – ${_day(to)}';
}

String _days(int count) => count == 1 ? '1 day' : '$count days';

class _Overview extends StatelessWidget {
  const _Overview({required this.items, required this.next});

  final List<LeaveRequest> items;
  final LeaveRequest? next;

  int _used(LeaveType type) {
    final year = DateTime.now().year;
    var total = 0;
    for (final item in items) {
      if (item.type != type || item.status != LeaveStatus.approved) continue;
      for (var i = 0; i < item.days; i++) {
        if (item.from.add(Duration(days: i)).year == year) total++;
      }
    }
    return total;
  }

  @override
  Widget build(BuildContext context) {
    final upcoming = next;
    final today = dateOnly(DateTime.now());
    final pending = items
        .where((item) => item.status == LeaveStatus.pending)
        .length;
    final unpaid = _used(LeaveType.unpaid);
    final maternity = _used(LeaveType.maternity);
    String? when;
    if (upcoming != null) {
      final gap = dateOnly(upcoming.from).difference(today).inDays;
      when = gap <= 0
          ? 'Happening now'
          : gap == 1
          ? 'Starts tomorrow'
          : 'Starts in $gap days';
    }
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: alphaPanel(bright: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'NEXT TIME OFF',
            style: AlphaType.mark(10, color: AlphaColors.mute, tracking: 1.8),
          ),
          const SizedBox(height: 10),
          if (upcoming == null)
            Text(
              'Nothing planned',
              style: AlphaType.body(18, weight: FontWeight.w700),
            )
          else
            Row(
              children: [
                _TypeIcon(type: upcoming.type, size: 44, bright: true),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _span(upcoming.from, upcoming.to),
                        style: AlphaType.body(17, weight: FontWeight.w800),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${upcoming.type.label}  ·  ${_days(upcoming.days)}  ·  $when',
                        style: AlphaType.body(13, color: AlphaColors.mist),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          const SizedBox(height: 18),
          const Divider(height: 1, color: AlphaColors.line),
          const SizedBox(height: 16),
          Row(
            children: [
              _Stat(value: '${_used(LeaveType.leave)}', label: 'Leave days'),
              _Stat(value: '${_used(LeaveType.wfh)}', label: 'WFH days'),
              _Stat(value: '$pending', label: 'Pending'),
            ],
          ),
          if (unpaid > 0 || maternity > 0) ...[
            const SizedBox(height: 12),
            Text(
              [
                if (unpaid > 0) '${_days(unpaid)} unpaid',
                if (maternity > 0) '${_days(maternity)} maternity',
              ].join('  ·  '),
              style: AlphaType.body(12, color: AlphaColors.mute),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            'Approved in ${DateTime.now().year}',
            style: AlphaType.body(11, color: AlphaColors.ghost),
          ),
        ],
      ),
    );
  }
}

class _LeftLeavesSheet extends StatefulWidget {
  const _LeftLeavesSheet();

  @override
  State<_LeftLeavesSheet> createState() => _LeftLeavesSheetState();
}

class _LeftLeavesSheetState extends State<_LeftLeavesSheet> {
  List<LeaveBalance>? _balances;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final balances = await LeaveDirectory.storedBalances();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = balances == null;
      _balances = balances;
    });
  }

  @override
  Widget build(BuildContext context) {
    final balances = _balances ?? const <LeaveBalance>[];
    final height = MediaQuery.sizeOf(context).height * 0.78;
    return SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text('Left leaves', style: AlphaType.display(32)),
                ),
                IconButton(
                  tooltip: 'Refresh from server',
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh, color: AlphaColors.white),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AlphaColors.white),
                  )
                : _failed
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Left leaves were not loaded from the server.',
                            textAlign: TextAlign.center,
                            style: AlphaType.body(15),
                          ),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: _load,
                            child: Text(
                              'TRY AGAIN',
                              style: AlphaType.mark(12, tracking: 1.2),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : balances.isEmpty
                ? Center(
                    child: Text(
                      'No users found.',
                      style: AlphaType.body(15, color: AlphaColors.mist),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    itemCount: balances.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) =>
                        _BalanceCard(balance: balances[index], showName: true),
                  ),
          ),
        ],
      ),
    );
  }
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.balance, this.showName = false});

  final LeaveBalance balance;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: alphaPanel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showName) ...[
            Row(
              children: [
                ChatAvatar(
                  name: balance.name,
                  employeeId: balance.employeeId,
                  size: 24,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    balance.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AlphaType.body(15, weight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ] else ...[
            Text(
              'LEAVE LEFT',
              style: AlphaType.mark(10, color: AlphaColors.mute, tracking: 1.8),
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              _Stat(
                value: '${balance.casualLeft} / ${balance.casualTotal}',
                label: 'Casual leave left',
              ),
              _Stat(
                value: '${balance.medicalLeft} / ${balance.medicalTotal}',
                label: 'Medical leave left',
              ),
            ],
          ),
          if (balance.casualPending > 0 || balance.medicalPending > 0) ...[
            const SizedBox(height: 8),
            Text(
              [
                if (balance.casualPending > 0)
                  '${_days(balance.casualPending)} casual pending',
                if (balance.medicalPending > 0)
                  '${_days(balance.medicalPending)} medical pending',
              ].join('  ·  '),
              style: AlphaType.body(12, color: AlphaColors.mute),
            ),
          ],
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: AlphaType.figures(28)),
          const SizedBox(height: 4),
          Text(label, style: AlphaType.body(12, color: AlphaColors.mist)),
        ],
      ),
    );
  }
}

class _AwayToday extends StatelessWidget {
  const _AwayToday({required this.items});

  final List<LeaveRequest> items;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: alphaPanel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'AWAY TODAY  ·  ${items.length}',
            style: AlphaType.mark(10, color: AlphaColors.mute, tracking: 1.8),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in items)
                Container(
                  padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AlphaColors.line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ChatAvatar(
                        name: item.name,
                        employeeId: item.employeeId,
                        size: 24,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        item.name.split(' ').first,
                        style: AlphaType.body(13, weight: FontWeight.w700),
                      ),
                      const SizedBox(width: 6),
                      Icon(item.type.icon, size: 14, color: AlphaColors.mute),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.label,
    required this.count,
    required this.children,
  });

  final String label;
  final int count;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 10),
            child: Text(
              '${label.toUpperCase()}  ·  $count',
              style: AlphaType.mark(10, color: AlphaColors.mute, tracking: 1.8),
            ),
          ),
          for (var index = 0; index < children.length; index++)
            RiseIn(
              delay: Duration(milliseconds: 30 * (index % 12)),
              child: children[index],
            ),
        ],
      ),
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.item,
    required this.showName,
    required this.busy,
    this.leftLabel,
    this.onApprove,
    this.onReject,
    this.onCancel,
  });

  final LeaveRequest item;
  final bool showName;
  final bool busy;
  final String? leftLabel;
  final VoidCallback? onApprove;
  final VoidCallback? onReject;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final pending = item.status == LeaveStatus.pending;
    final closed =
        item.status == LeaveStatus.rejected ||
        item.status == LeaveStatus.cancelled;
    final deciding = onApprove != null || onReject != null;
    final meta = item.decidedBy.isNotEmpty && !pending
        ? '${item.status.label} by ${item.decidedBy}'
        : 'Applied ${_day(item.appliedAt)}';
    return Opacity(
      opacity: closed ? 0.55 : 1,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AlphaColors.panel,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: pending ? AlphaColors.mist : AlphaColors.line,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DateBadge(from: item.from, to: item.to),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (showName) ...[
                            ChatAvatar(
                              name: item.name,
                              employeeId: item.employeeId,
                              size: 22,
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Text(
                              showName ? item.name : item.type.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AlphaType.body(
                                16,
                                weight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _StatusPill(status: item.status),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(
                            item.type.icon,
                            size: 14,
                            color: AlphaColors.mist,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              [
                                if (showName) item.type.label,
                                _days(item.days),
                                if (!isSameDay(item.from, item.to))
                                  _span(item.from, item.to),
                              ].join('  ·  '),
                              style: AlphaType.body(
                                13,
                                color: AlphaColors.mist,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (item.reason.trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          item.reason.trim(),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: AlphaType.body(14, height: 1.4),
                        ),
                      ],
                      if (leftLabel != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          leftLabel!,
                          style: AlphaType.body(
                            14,
                            weight: FontWeight.w700,
                            color: AlphaColors.white,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        meta,
                        style: AlphaType.body(12, color: AlphaColors.mute),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (busy) ...[
              const SizedBox(height: 14),
              const Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AlphaColors.mist,
                  ),
                ),
              ),
            ] else if (deciding) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _Button(
                      label: 'DECLINE',
                      icon: Icons.close,
                      onTap: onReject,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _Button(
                      label: 'APPROVE',
                      icon: Icons.check,
                      bright: true,
                      onTap: onApprove,
                    ),
                  ),
                ],
              ),
            ] else if (onCancel != null) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onCancel,
                  child: Text(
                    pending ? 'WITHDRAW' : 'CANCEL',
                    style: AlphaType.mark(
                      11,
                      color: AlphaColors.mist,
                      tracking: 1.2,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DateBadge extends StatelessWidget {
  const _DateBadge({required this.from, required this.to});

  final DateTime from;
  final DateTime to;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 56,
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: AlphaColors.ink,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        children: [
          Text(
            monthShort(from),
            style: AlphaType.mark(10, color: AlphaColors.mute, tracking: 1.4),
          ),
          const SizedBox(height: 2),
          Text('${from.day}', style: AlphaType.figures(24)),
          const SizedBox(height: 2),
          Text(
            isSameDay(from, to) ? weekdayShort(from) : 'TO ${to.day}',
            style: AlphaType.mark(9, color: AlphaColors.mute, tracking: 1.2),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final LeaveStatus status;

  @override
  Widget build(BuildContext context) {
    final approved = status == LeaveStatus.approved;
    final rejected = status == LeaveStatus.rejected;
    final pending = status == LeaveStatus.pending;
    final label = switch (status) {
      LeaveStatus.pending => 'PENDING',
      LeaveStatus.approved => 'APPROVED',
      LeaveStatus.rejected => 'DECLINED',
      LeaveStatus.cancelled => 'CANCELLED',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: approved ? AlphaColors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: rejected
              ? AlphaColors.warning
              : approved || pending
              ? AlphaColors.white
              : AlphaColors.line,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pending) ...[
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: AlphaColors.white,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: AlphaType.mark(
              9,
              tracking: 1.2,
              color: approved
                  ? AlphaColors.black
                  : rejected
                  ? AlphaColors.warning
                  : AlphaColors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _TypeIcon extends StatelessWidget {
  const _TypeIcon({required this.type, this.size = 40, this.bright = false});

  final LeaveType type;
  final double size;
  final bool bright;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bright ? AlphaColors.white : AlphaColors.ink,
        borderRadius: BorderRadius.circular(size * 0.32),
        border: Border.all(
          color: bright ? AlphaColors.white : AlphaColors.line,
        ),
      ),
      child: Icon(
        type.icon,
        size: size * 0.48,
        color: bright ? AlphaColors.black : AlphaColors.white,
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.title,
    required this.detail,
    this.action,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String detail;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        children: [
          Icon(icon, size: 30, color: AlphaColors.mist),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AlphaType.body(16, weight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: AlphaType.body(13, color: AlphaColors.mute),
          ),
          if (action != null && onAction != null) ...[
            const SizedBox(height: 16),
            _Button(
              label: action!,
              icon: Icons.add,
              bright: true,
              onTap: onAction,
            ),
          ],
        ],
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({
    required this.label,
    required this.onTap,
    this.icon,
    this.bright = false,
  });

  final String label;
  final IconData? icon;
  final bool bright;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = bright ? AlphaColors.black : AlphaColors.white;
    return Material(
      color: bright ? AlphaColors.white : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: bright ? AlphaColors.white : AlphaColors.line,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                style: AlphaType.mark(11, tracking: 1.3, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({
    required this.icon,
    required this.onTap,
    this.bright = false,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final bool bright;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: bright ? AlphaColors.white : Colors.transparent,
      shape: CircleBorder(
        side: BorderSide(color: bright ? AlphaColors.white : AlphaColors.line),
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 52,
          height: 52,
          child: Icon(
            icon,
            color: bright ? AlphaColors.black : AlphaColors.white,
          ),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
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
      child: AnimatedContainer(
        duration: AlphaMotion.press,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? AlphaColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AlphaColors.white : AlphaColors.line,
          ),
        ),
        child: Text(
          '$label  $count',
          style: AlphaType.body(
            13,
            color: selected ? AlphaColors.black : AlphaColors.white,
            weight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

const _week = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

class _ApplySheet extends StatefulWidget {
  const _ApplySheet({required this.existing});

  final List<LeaveRequest> existing;

  @override
  State<_ApplySheet> createState() => _ApplySheetState();
}

class _ApplySheetState extends State<_ApplySheet> {
  final _reason = TextEditingController();
  LeaveType _type = LeaveType.casual;
  late DateTime _from;
  late DateTime _to;
  late DateTime _visible;
  bool _pickingEnd = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _from = dateOnly(DateTime.now());
    _to = _from;
    _visible = DateTime(_from.year, _from.month);
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  DateTime get _today => dateOnly(DateTime.now());

  bool get _maternity => _type == LeaveType.maternity;

  DateTime get _end => _maternity
      ? _from.add(const Duration(days: LeaveDirectory.maternityDays - 1))
      : _to;

  int get _count => _end.difference(_from).inDays + 1;

  void _pick(DateTime day) {
    final date = dateOnly(day);
    if (date.isBefore(_today)) return;
    setState(() {
      _error = null;
      if (_maternity) {
        _from = date;
        _to = date;
        return;
      }
      if (_pickingEnd && !date.isBefore(_from)) {
        _to = date;
        _pickingEnd = false;
      } else {
        _from = date;
        _to = date;
        _pickingEnd = true;
      }
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final account = SessionScope.of(context).account;
    if (account == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final name = account.name.trim().isEmpty
        ? account.employeeId
        : account.name.trim();
    final failure = await LeaveDirectory.apply(
      employeeId: account.employeeId,
      name: name,
      type: _type,
      from: _from,
      to: _end,
      reason: _reason.text,
      existing: widget.existing,
    );
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _saving = false;
        _error = failure;
      });
      return;
    }
    unawaited(
      ActivityLog.record(
        kind: ActivityKind.leave,
        text:
            '$name applied for ${_type.label.toLowerCase()}, '
            '${_span(_from, _end)} (${_days(_count)}).',
        actorId: account.employeeId,
        actorName: name,
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ready = _reason.text.trim().isNotEmpty && !_saving;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        22,
        0,
        22,
        22 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          Text(
            'APPLY',
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
          ),
          const SizedBox(height: 2),
          Text('Time off', style: AlphaType.display(30)),
          const SizedBox(height: 14),
          _label('Type'),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = (constraints.maxWidth - 8) / 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final type in LeaveType.values)
                    if (type != LeaveType.leave)
                      SizedBox(
                        width: width,
                        child: _TypeCard(
                          type: type,
                          selected: _type == type,
                          onTap: _saving
                              ? null
                              : () => setState(() {
                                  _type = type;
                                  _pickingEnd = false;
                                  _error = null;
                                }),
                        ),
                      ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          _label(_maternity ? 'First day' : 'Dates'),
          _calendar(),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AlphaColors.ink,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AlphaColors.line),
            ),
            child: Row(
              children: [
                Icon(_type.icon, size: 16, color: AlphaColors.mist),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _span(_from, _end),
                        style: AlphaType.body(14, weight: FontWeight.w800),
                      ),
                      Text(
                        _pickingEnd
                            ? 'Tap the last day'
                            : _maternity
                            ? 'Ends automatically after ${LeaveDirectory.maternityDays} days'
                            : 'Tap a day to start again',
                        style: AlphaType.body(11, color: AlphaColors.mute),
                      ),
                    ],
                  ),
                ),
                Text(_days(_count), style: AlphaType.figures(14)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _label('Reason'),
          TextField(
            controller: _reason,
            minLines: 1,
            maxLines: 4,
            onChanged: (_) => setState(() => _error = null),
            style: AlphaType.body(14),
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'A short note for your approver',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(
                  Icons.error_outline,
                  size: 16,
                  color: AlphaColors.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    style: AlphaType.body(13, color: AlphaColors.warning),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: Material(
              color: ready ? AlphaColors.white : AlphaColors.ghost,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                onTap: ready ? _submit : null,
                borderRadius: BorderRadius.circular(14),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    _saving
                        ? 'SENDING'
                        : 'SEND FOR APPROVAL  ·  ${_days(_count).toUpperCase()}',
                    textAlign: TextAlign.center,
                    style: AlphaType.mark(
                      12,
                      color: ready ? AlphaColors.black : AlphaColors.mute,
                      tracking: 1.4,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _label(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text.toUpperCase(),
        style: AlphaType.mark(10, color: AlphaColors.mute, tracking: 1.8),
      ),
    );
  }

  Widget _calendar() {
    final first = DateTime(_today.year, _today.month);
    final last = DateTime(_today.year + 1, _today.month);
    final days = DateTime(_visible.year, _visible.month + 1, 0).day;
    final lead = DateTime(_visible.year, _visible.month).weekday - 1;
    final canBack = _visible.isAfter(first);
    final canForward = _visible.isBefore(last);
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 20,
                onPressed: canBack
                    ? () => setState(
                        () => _visible = DateTime(
                          _visible.year,
                          _visible.month - 1,
                        ),
                      )
                    : null,
                icon: Icon(
                  Icons.chevron_left,
                  color: canBack ? AlphaColors.white : AlphaColors.ghost,
                ),
              ),
              Expanded(
                child: Text(
                  '${monthShort(_visible)}  ${_visible.year}',
                  textAlign: TextAlign.center,
                  style: AlphaType.figures(13),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 20,
                onPressed: canForward
                    ? () => setState(
                        () => _visible = DateTime(
                          _visible.year,
                          _visible.month + 1,
                        ),
                      )
                    : null,
                icon: Icon(
                  Icons.chevron_right,
                  color: canForward ? AlphaColors.white : AlphaColors.ghost,
                ),
              ),
            ],
          ),
          Row(
            children: [
              for (final label in _week)
                Expanded(
                  child: Center(
                    child: Text(
                      label,
                      style: AlphaType.figures(10, color: AlphaColors.ghost),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          GridView(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisExtent: 34,
            ),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (var i = 0; i < lead; i++) const SizedBox.shrink(),
              for (var day = 1; day <= days; day++)
                _CalendarDay(
                  date: DateTime(_visible.year, _visible.month, day),
                  from: _from,
                  to: _end,
                  today: _today,
                  onTap: _saving
                      ? null
                      : () =>
                            _pick(DateTime(_visible.year, _visible.month, day)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TypeCard extends StatelessWidget {
  const _TypeCard({
    required this.type,
    required this.selected,
    required this.onTap,
  });

  final LeaveType type;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AlphaColors.white : AlphaColors.panel,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: AlphaMotion.press,
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AlphaColors.white : AlphaColors.line,
            ),
          ),
          child: Row(
            children: [
              Icon(
                type.icon,
                size: 18,
                color: selected ? AlphaColors.black : AlphaColors.white,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      type.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(
                        13,
                        weight: FontWeight.w800,
                        color: selected ? AlphaColors.black : AlphaColors.white,
                      ),
                    ),
                    Text(
                      type.hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(
                        10,
                        color: selected ? AlphaColors.ghost : AlphaColors.mute,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CalendarDay extends StatelessWidget {
  const _CalendarDay({
    required this.date,
    required this.from,
    required this.to,
    required this.today,
    required this.onTap,
  });

  final DateTime date;
  final DateTime from;
  final DateTime to;
  final DateTime today;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final past = date.isBefore(today);
    final start = isSameDay(date, from);
    final end = isSameDay(date, to);
    final inside = !date.isBefore(from) && !date.isAfter(to);
    final edge = start || end;
    final span = inside && !isSameDay(from, to);
    final band = AlphaColors.white.withValues(alpha: 0.16);
    return GestureDetector(
      onTap: past ? null : onTap,
      behavior: HitTestBehavior.opaque,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (span)
            Positioned(
              top: 4,
              bottom: 4,
              left: 0,
              right: 0,
              child: Row(
                children: [
                  Expanded(
                    child: ColoredBox(color: start ? Colors.transparent : band),
                  ),
                  Expanded(
                    child: ColoredBox(color: end ? Colors.transparent : band),
                  ),
                ],
              ),
            ),
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: edge
                  ? AlphaColors.white
                  : span
                  ? AlphaColors.white.withValues(alpha: 0.22)
                  : Colors.transparent,
              shape: BoxShape.circle,
              border: isSameDay(date, today) && !inside
                  ? Border.all(color: AlphaColors.mute)
                  : null,
            ),
            child: Text(
              '${date.day}',
              style: AlphaType.figures(
                12,
                color: edge
                    ? AlphaColors.black
                    : past
                    ? AlphaColors.ghost
                    : AlphaColors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
