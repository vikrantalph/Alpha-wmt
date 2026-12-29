import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/firestore/activity_log.dart';
import '../../../data/notifications/task_chat_link.dart';
import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../core/widgets/motion.dart';
import '../leaves/leaves_view.dart';
import '../tasks/tasks_view.dart';

enum _Show { all, punches, tasks, comments, leaves }

/// Admins see everything in the studio.
/// Everyone else sees what other people did for them: assigned tasks, mentions, punches.
class ActivityView extends StatefulWidget {
  const ActivityView({super.key});

  @override
  State<ActivityView> createState() => _ActivityViewState();
}

class _ActivityViewState extends State<ActivityView> {
  List<Activity> _items = const [];
  _Show _show = _Show.all;
  bool _loading = true;
  String? _error;
  DateTime? _seenBeforeOpen;
  static const _pageSize = 20;
  DocumentSnapshot<Map<String, dynamic>>? _cursor;
  List<Activity>? _localItems;
  int _localOffset = 0;
  bool _hasMore = false;
  bool _loadingMore = false;
  String? _moreError;
  int _request = 0;

  /// The row whose task is being looked up.
  String? _opening;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final session = SessionScope.of(context);
    _seenBeforeOpen = session.activitySeenAt;
    final id = session.account?.employeeId ?? '';
    final request = ++_request;
    final page = await ActivityLog.pageFor(
      admin: session.isAdmin,
      employeeId: id,
      limit: _pageSize,
    );
    if (!mounted || request != _request) return;
    setState(() {
      _loading = false;
      _loadingMore = false;
      _moreError = null;
      _error = page == null ? 'Activity was not loaded.' : null;
      _items = page?.items ?? const [];
      _cursor = page?.cursor;
      _localItems = page?.localItems;
      _localOffset = page?.localOffset ?? 0;
      _hasMore = page?.hasMore ?? false;
    });
    final newest = _items.isEmpty ? null : _items.first.at;
    await session.markActivitySeen(newest: newest);
    if (mounted) _loadMoreIfShort();
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final session = SessionScope.of(context);
    final id = session.account?.employeeId ?? '';
    final request = _request;
    setState(() {
      _loadingMore = true;
      _moreError = null;
    });
    final page = await ActivityLog.pageFor(
      admin: session.isAdmin,
      employeeId: id,
      limit: _pageSize,
      after: _cursor,
      localOffset: _localOffset,
      localItems: _localItems,
    );
    if (!mounted || request != _request) return;
    if (page == null) {
      setState(() {
        _loadingMore = false;
        _moreError = 'More activity was not loaded.';
      });
      return;
    }
    final known = {for (final item in _items) item.id};
    setState(() {
      _loadingMore = false;
      _items = [
        ..._items,
        for (final item in page.items)
          if (!known.contains(item.id)) item,
      ];
      _cursor = page.cursor;
      _localItems = page.localItems;
      _localOffset = page.localOffset;
      _hasMore = page.hasMore;
    });
    _loadMoreIfShort();
  }

  void _loadMoreIfShort() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_hasMore || _loadingMore || _moreError != null) return;
      final visible = _items.where((item) => _matches(item, _show)).length;
      if (visible == 0) _loadMore();
    });
  }

  bool _onScroll(ScrollNotification notice) {
    if (notice.metrics.axis != Axis.vertical) return false;
    if (notice.metrics.extentAfter < 240 && _moreError == null) {
      _loadMore();
    }
    return false;
  }

  bool _isUnread(Activity item) {
    final since = _seenBeforeOpen;
    if (since == null) return false;
    final me =
        SessionScope.of(context).account?.employeeId.trim().toUpperCase() ?? '';
    if (me.isNotEmpty && item.actorId.trim().toUpperCase() == me) {
      return false;
    }
    return item.at.isAfter(since);
  }

  bool _matches(Activity item, _Show show) {
    return switch (show) {
      _Show.all => true,
      _Show.punches =>
        item.kind == ActivityKind.punchIn || item.kind == ActivityKind.punchOut,
      _Show.tasks =>
        item.kind == ActivityKind.taskAdded ||
            item.kind == ActivityKind.taskAssigned ||
            item.kind == ActivityKind.taskClosed ||
            item.kind == ActivityKind.taskReopened,
      _Show.comments =>
        item.kind == ActivityKind.comment || item.kind == ActivityKind.mention,
      _Show.leaves => item.kind == ActivityKind.leave,
    };
  }

  @override
  Widget build(BuildContext context) {
    final admin = SessionScope.of(context).isAdmin;
    final visible = [
      for (final item in _items)
        if (_matches(item, _show)) item,
    ];
    return RefreshIndicator(
      color: AlphaColors.black,
      backgroundColor: AlphaColors.white,
      onRefresh: _load,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
          children: [
            Text(
              admin ? 'STUDIO' : 'FOR YOU',
              style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
            ),
            Text('Activity', style: AlphaType.display(48)),
            const SizedBox(height: 16),
            if (admin) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final show in _Show.values) ...[
                      _ShowChip(
                        label: switch (show) {
                          _Show.all => 'All',
                          _Show.punches => 'Punches',
                          _Show.tasks => 'Tasks',
                          _Show.comments => 'Comments',
                          _Show.leaves => 'Leaves',
                        },
                        count: _items
                            .where((item) => _matches(item, show))
                            .length,
                        selected: _show == show,
                        onTap: () {
                          setState(() => _show = show);
                          _loadMoreIfShort();
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 40),
                child: Center(
                  child: CircularProgressIndicator(color: AlphaColors.white),
                ),
              )
            else if (_error != null)
              Text(
                _error!,
                style: AlphaType.body(14, color: AlphaColors.warning),
              )
            else if (visible.isEmpty)
              Text(
                admin ? 'Nothing has happened yet.' : 'When someone assigns you a task or mentions you, it shows here.',
                style: AlphaType.body(14, color: AlphaColors.mute),
              )
            else
              ..._grouped(visible),
            if (!_loading && _loadingMore)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AlphaColors.white,
                    ),
                  ),
                ),
              ),
            if (!_loading && _moreError != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Column(
                  children: [
                    Text(
                      _moreError!,
                      style: AlphaType.body(14, color: AlphaColors.warning),
                    ),
                    TextButton(
                      onPressed: _loadMore,
                      child: Text(
                        'TRY AGAIN',
                        style: AlphaType.mark(12, tracking: 1.2),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _grouped(List<Activity> items) {
    final widgets = <Widget>[];
    DateTime? day;
    for (var index = 0; index < items.length; index++) {
      final item = items[index];
      if (day == null || !isSameDay(day, item.at)) {
        day = dateOnly(item.at);
        widgets.add(
          Padding(
            padding: EdgeInsets.only(top: widgets.isEmpty ? 0 : 18, bottom: 8),
            child: Text(
              isSameDay(day, DateTime.now())
                  ? 'TODAY'
                  : formatDay(day).toUpperCase(),
              style: AlphaType.mark(11, color: AlphaColors.mute, tracking: 1.6),
            ),
          ),
        );
      }
      widgets.add(
        RiseIn(
          delay: Duration(milliseconds: 20 * (index % 15)),
          child: _ActivityRow(
            item: item,
            unread: _isUnread(item),
            opening: _opening == item.id,
            onTap: () => _open(item),
          ),
        ),
      );
    }
    return widgets;
  }

  Future<void> _open(Activity item) async {
    if (_opening != null) return;
    if (TaskChatLink.matches(item.ref)) {
      TaskChatLink.open(item.ref);
      return;
    }
    final session = SessionScope.of(context);
    switch (item.kind) {
      case ActivityKind.punchIn || ActivityKind.punchOut:
        session.selectTab(StudioTab.floor);
      case ActivityKind.leave:
        await openLeaves(context);
        if (mounted) await _load();
      case ActivityKind.taskAdded ||
          ActivityKind.taskAssigned ||
          ActivityKind.taskClosed ||
          ActivityKind.taskReopened ||
          ActivityKind.comment ||
          ActivityKind.mention:
        if (item.ref.startsWith(chatRef)) {
          final desktop =
              defaultTargetPlatform == TargetPlatform.macOS ||
              defaultTargetPlatform == TargetPlatform.windows;
          if (desktop) {
            session.openChatRoom(item.ref.substring(chatRef.length));
            return;
          }
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AlphaColors.ink,
              content: Text(
                'Chat opens in the desktop app.',
                style: AlphaType.body(14),
              ),
            ),
          );
          return;
        }
        final onCommenter =
            item.kind == ActivityKind.comment ||
            item.kind == ActivityKind.mention;
        if (item.ref.isNotEmpty) {
          setState(() => _opening = item.id);
          final shown = await openTaskById(
            context,
            taskId: item.ref,
            ownerId: item.ownerId.isNotEmpty
                ? item.ownerId
                : onCommenter
                ? item.actorId
                : item.targetId,
            ownerName: item.ownerId.isNotEmpty
                ? item.ownerName
                : onCommenter
                ? item.actorName
                : item.targetName,
          );
          if (!mounted) return;
          setState(() => _opening = null);
          if (shown) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AlphaColors.ink,
              content: Text(
                'That task was removed. Showing tasks.',
                style: AlphaType.body(14),
              ),
            ),
          );
        }
        session.selectTab(StudioTab.tasks);
    }
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.item,
    required this.unread,
    required this.opening,
    required this.onTap,
  });

  final Activity item;
  final bool unread;
  final bool opening;
  final VoidCallback onTap;

  IconData get _icon => switch (item.kind) {
    ActivityKind.punchIn => Icons.login,
    ActivityKind.punchOut => Icons.logout,
    ActivityKind.taskAdded => Icons.add_task,
    ActivityKind.taskAssigned => Icons.assignment_ind_outlined,
    ActivityKind.taskClosed => Icons.check_circle_outline,
    ActivityKind.taskReopened => Icons.replay,
    ActivityKind.comment => Icons.chat_bubble_outline,
    ActivityKind.mention => Icons.alternate_email,
    ActivityKind.leave => Icons.event_available_outlined,
  };

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: unread ? AlphaColors.ink : AlphaColors.panel,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: unread ? AlphaColors.mist : AlphaColors.line,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _icon,
                  size: 18,
                  color: unread ? AlphaColors.white : AlphaColors.mist,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    item.text,
                    style: AlphaType.body(
                      14,
                      weight: unread ? FontWeight.w700 : FontWeight.w400,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (unread)
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AlphaColors.white,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'NEW',
                          style: AlphaType.mark(
                            9,
                            color: AlphaColors.black,
                            tracking: 1.1,
                          ),
                        ),
                      ),
                    Text(
                      formatHm(item.at),
                      style: AlphaType.body(12, color: AlphaColors.mute),
                    ),
                    const SizedBox(height: 6),
                    if (opening)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AlphaColors.mist,
                        ),
                      )
                    else
                      const Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: AlphaColors.mute,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShowChip extends StatelessWidget {
  const _ShowChip({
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
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
