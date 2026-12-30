import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/chat/chat_directory.dart';
import '../../../data/firestore/profile_photo.dart';
import '../../../data/music/music_controller.dart';
import '../../../data/notifications/device_activity.dart';
import '../../../data/notifications/push_link.dart';
import '../../../data/notifications/task_chat_link.dart';
import '../../../data/notifications/task_notifications.dart';
import '../../../domain/models/chat.dart';
import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../session/session_controller.dart';
import '../../core/widgets/brand_logo.dart';
import '../../core/widgets/motion.dart';
import '../activity/activity_view.dart';
import '../ai/alpha_ai_view.dart';
import '../admin/admin_punches_view.dart';
import '../admin/project_task_manager.dart';
import '../admin/projects_view.dart';
import '../admin/admin_ratings.dart';
import '../admin/admin_settings_view.dart';
import '../admin/admin_tasks_view.dart';
import '../admin/admin_week_view.dart';
import '../chat/chat_message.dart';
import '../chat/chat_view.dart';
import '../home/home_view.dart';
import '../leaves/leaves_view.dart';
import '../profile/profile_view.dart';
import '../rating/rating_view.dart';
import '../tasks/tasks_view.dart';
import '../time/week_view.dart';
import '../tools/music_bar.dart';
import '../tools/tools_view.dart';

// The month calendar stays off. Floor, tasks, chat, the week, and profile are live.

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.onSignOut});

  final VoidCallback onSignOut;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  bool _dialogOpen = false;
  ChatDirectory? _listening;
  String? _wantRoom;
  String _wantTitle = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    TaskChatLink.pending.addListener(_openTaskChat);
    PushLink.pending.addListener(_openPush);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ProfilePhoto.loadAll());
      final session = SessionScope.of(context);
      session.settlePlannedTasks();
      final me = session.account?.employeeId ?? '';
      if (me.isNotEmpty) unawaited(ProfilePhoto.read(me));
      TaskChatLink.start((body) => TaskNotifications.linkFor(me, body));
      _openTaskChat();
      _openPush();
    });
  }

  void _openTaskChat() {
    final link = TaskChatLink.pending.value;
    if (link == null || !mounted) return;
    TaskChatLink.pending.value = null;
    openTaskChatLink(context, link);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    TaskChatLink.pending.removeListener(_openTaskChat);
    PushLink.pending.removeListener(_openPush);
    TaskChatLink.stop();
    _listening?.removeListener(_onChatChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _chat?.setForeground(state == AppLifecycleState.resumed);
    DeviceActivity.setLifecycle(state);
    if (state != AppLifecycleState.resumed || !mounted) return;
    final session = SessionScope.of(context);
    session.settlePlannedTasks();
    session.refreshActivityUnread();
    _openPush();
  }

  ChatDirectory? get _chat =>
      mounted ? SessionScope.of(context).chat : _listening;

  /// Chat lives with the session so alerts start before the welcome screen ends.
  void _alignChat(SessionController session) {
    final current = session.chat;
    if (_listening == current) {
      _onChatChanged();
      return;
    }
    _listening?.removeListener(_onChatChanged);
    _listening = current;
    current?.addListener(_onChatChanged);
    if (current == null) {
      DeviceActivity.setOpenChat(null, visible: false);
      return;
    }
    _onChatChanged();
  }

  void _onChatChanged() {
    _syncOpenChat();
    _openWantedRoom();
  }

  void _syncOpenChat() {
    if (!mounted) return;
    final visible = SessionScope.of(context).tab == StudioTab.chat;
    final chat = SessionScope.of(context).chat;
    DeviceActivity.setOpenChat(chat?.openId, visible: visible);
  }

  void _openWantedRoom() {
    if (!mounted) return;
    final chat = _chat;
    if (chat == null) return;
    final id = _wantRoom?.trim() ?? '';
    if (id.isEmpty && _wantTitle.trim().isEmpty) return;
    final room =
        (id.isEmpty ? null : chat.roomById(id)) ??
        (id.isNotEmpty && id == notesRoomId(chat.me) ? chat.notesRoom : null) ??
        (chat.ready ? _roomTitled(_wantTitle) : null);
    if (room == null) return;
    _wantRoom = null;
    _wantTitle = '';
    if (SessionScope.of(context).tab != StudioTab.chat) {
      SessionScope.of(context).openChatRoom(room.id);
    }
    chat.openRoom(room);
  }

  ChatRoom? _roomTitled(String title) {
    final chat = _chat;
    final plain = title.trim();
    if (chat == null || plain.isEmpty) return null;
    final heading = plain.endsWith(' · thread')
        ? plain.substring(0, plain.length - ' · thread'.length).trim()
        : plain;
    for (final room in [...chat.channels, ...chat.directs]) {
      if (room.title == heading || room.name == heading) return room;
    }
    return null;
  }

  void _openPush() {
    final notice = PushLink.pending.value;
    if (notice == null || !mounted) return;
    PushLink.pending.value = null;
    _followNotice(notice);
  }

  Future<void> _followNotice(PushNotice notice) async {
    if (!mounted) return;
    final session = SessionScope.of(context);
    var target = notice.target;
    if (target == PushTarget.activity &&
        notice.kind.trim().isEmpty &&
        notice.roomId.trim().isEmpty &&
        _roomTitled(notice.title) != null) {
      target = PushTarget.chat;
    }
    switch (target) {
      case PushTarget.chat:
        final room = notice.roomId.trim();
        _wantTitle = notice.title;
        if (room.isEmpty) {
          _wantRoom = '';
          session.selectTab(StudioTab.chat);
          _openWantedRoom();
          return;
        }
        _wantRoom = room;
        session.openChatRoom(room);
        _openWantedRoom();
      case PushTarget.floor:
        session.selectTab(StudioTab.floor);
      case PushTarget.tasks:
        session.selectTab(StudioTab.tasks);
      case PushTarget.leave:
        await openLeaves(context);
      case PushTarget.taskChat:
        if (TaskChatLink.supported) {
          TaskChatLink.open(notice.link);
          return;
        }
        session.selectTab(StudioTab.tasks);
      case PushTarget.activity:
        session.selectTab(StudioTab.activity);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _alignChat(SessionScope.of(context));
    final roomId = SessionScope.of(context).takeChatRoom();
    if (roomId != null && roomId.isNotEmpty) _wantRoom = roomId;
    _openWantedRoom();
    final notice = SessionScope.of(context).pendingMissed;
    if (notice == null || _dialogOpen) return;
    _dialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showMissed(notice);
    });
  }

  Future<void> _showMissed(Shift notice) async {
    if (!mounted) return;
    if (!dateOnly(notice.start).isBefore(dateOnly(DateTime.now()))) {
      await SessionScope.of(context).acknowledgeMissedPunch();
      _dialogOpen = false;
      return;
    }
    SessionScope.of(context).selectTab(StudioTab.floor);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _MissedPunchDialog(shift: notice),
    );
    if (!mounted) return;
    _dialogOpen = false;
  }

  bool get _desktop {
    final platform = defaultTargetPlatform;
    return platform == TargetPlatform.macOS ||
        platform == TargetPlatform.windows;
  }

  Widget _chatPage() {
    final chat = _chat;
    if (chat == null) return const SizedBox.shrink();
    final admin = SessionScope.of(context).isAdmin;
    return ChatView(desk: chat, adminId: admin ? chat.me : null);
  }

  Widget _page(SessionController session) {
    if (!_desktop &&
        (session.tab == StudioTab.rating ||
            session.tab == StudioTab.time ||
            session.tab == StudioTab.projects)) {
      return session.isAdmin
          ? const AdminTasksView()
          : session.isCare
          ? AdminTasksView(departments: session.careDepartmentNames)
          : const TasksView();
    }
    return switch (session.tab) {
      StudioTab.chat => _chatPage(),
      StudioTab.ai => _desktop ? const AlphaAiView() : const SizedBox.shrink(),
      StudioTab.tools =>
        _desktop && session.music != null && session.videos != null
            ? ToolsView(
                music: session.music!,
                videos: session.videos!,
                isAdmin: session.isAdmin,
              )
            : const SizedBox.shrink(),
      StudioTab.activity => const ActivityView(),
      StudioTab.rating =>
        session.isAdmin ? const AdminRatingsPage() : const RatingView(),
      StudioTab.time =>
        session.isAdmin ? const AdminWeekView() : const WeekView(),
      StudioTab.tasks =>
        session.isAdmin
            ? const AdminTasksView()
            : session.isCare
            ? AdminTasksView(departments: session.careDepartmentNames)
            : const TasksView(),
      StudioTab.projects =>
        session.canOpenProjects ? const ProjectsView() : const TasksView(),
      StudioTab.you =>
        session.isAdmin
            ? AdminSettingsView(onSignOut: widget.onSignOut)
            : ProfileView(onSignOut: widget.onSignOut),
      StudioTab.floor =>
        session.isAdmin
            ? AdminPunchesView(onSignedOut: widget.onSignOut)
            : session.isCare
            ? AdminPunchesView(
                onSignedOut: widget.onSignOut,
                departments: session.careDepartmentNames,
                managing: false,
                selfPunch: true,
              )
            : HomeView(onSignedOut: widget.onSignOut),
    };
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    _onChatChanged();
    final items = _items(session, desktop: _desktop);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = _desktop && constraints.maxWidth >= 960;
        final fullWidth =
            session.tab == StudioTab.chat ||
            session.tab == StudioTab.ai ||
            session.tab == StudioTab.tools ||
            (session.tab == StudioTab.rating && !session.isAdmin);
        // Wide Mac/Windows windows keep content centered but use most of
        // the space so cards are not a thin strip with empty sides.
        final page = fullWidth
            ? _page(session)
            : Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: wide
                        ? (constraints.maxWidth - 88).clamp(960, 1280)
                        : 640,
                  ),
                  child: _page(session),
                ),
              );
        final music = session.music;
        Widget withMusic(Widget child) {
          if (!_desktop || music == null) return child;
          return Column(
            children: [
              Expanded(child: child),
              MusicBar(
                music: music,
                onOpen: () {
                  if (music.inRoom) music.showTab(2);
                  music.show(ToolsPage.music);
                  session.selectTab(StudioTab.tools);
                },
              ),
            ],
          );
        }

        if (!wide) {
          return Scaffold(
            backgroundColor: AlphaColors.black,
            body: Stack(
              children: [
                if (!fullWidth) const AmbientRing(),
                SafeArea(child: withMusic(page)),
              ],
            ),
            bottomNavigationBar: _Bar(items: items),
          );
        }
        return Scaffold(
          backgroundColor: AlphaColors.black,
          body: Row(
            children: [
              _Rail(items: items, chat: session.chat),
              const VerticalDivider(width: 1, color: AlphaColors.line),
              Expanded(
                child: SafeArea(
                  child: withMusic(
                    Stack(
                      children: [if (!fullWidth) const AmbientRing(), page],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MissedPunchDialog extends StatefulWidget {
  const _MissedPunchDialog({required this.shift});

  final Shift shift;

  @override
  State<_MissedPunchDialog> createState() => _MissedPunchDialogState();
}

class _MissedPunchDialogState extends State<_MissedPunchDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _punchOut() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final failure = await SessionScope.of(context).closePendingPunchOut();
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _busy = false;
        _error = failure;
      });
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final shift = widget.shift;
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const _WarningDot(),
                const SizedBox(width: 8),
                Text(
                  'PUNCH OUT PENDING',
                  style: AlphaType.mark(12, tracking: 1.4),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'You punched in at ${formatHm(shift.start)} on ${formatDay(shift.start)} and did not punch out.',
              style: AlphaType.body(15),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: AlphaType.body(14, color: AlphaColors.warning),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _busy ? null : _punchOut,
                child: Text(
                  _busy ? 'SAVING' : 'PUNCH OUT',
                  style: AlphaType.mark(13, tracking: 1.2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WarningDot extends StatelessWidget {
  const _WarningDot();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 8,
      height: 8,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AlphaColors.warning,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({required this.items, this.chat});

  final List<_Destination> items;
  final ChatDirectory? chat;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final account = session.account;
    final name = (account?.name.trim().isNotEmpty ?? false)
        ? account!.name.trim()
        : session.employee.name.trim();
    final code = (account?.employeeId.trim().isNotEmpty ?? false)
        ? account!.employeeId.trim()
        : session.employee.code;
    return Container(
      width: 220,
      padding: const EdgeInsets.fromLTRB(18, 24, 18, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BrandLogo(size: 42),
          const SizedBox(height: 14),
          Text('THE ALPHA\nAGENCY', style: AlphaType.mark(13, tracking: 1.4)),
          const SizedBox(height: 28),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final item in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _RailItem(
                        item: item,
                        selected: session.tab == item.tab,
                        onTap: () => session.selectTab(item.tab),
                        chat: item.tab == StudioTab.chat ? chat : null,
                        activity: item.tab == StudioTab.activity,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const Divider(height: 1, color: AlphaColors.line),
          const SizedBox(height: 14),
          Material(
            color: session.tab == StudioTab.you
                ? AlphaColors.white
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              onTap: () => session.selectTab(StudioTab.you),
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: ValueListenableBuilder<int>(
                  valueListenable: ProfilePhoto.changes,
                  builder: (context, _, _) {
                    final photo = ProfilePhoto.of(code);
                    final selected = session.tab == StudioTab.you;
                    final identity = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name.isEmpty ? 'You' : name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AlphaType.body(
                            14,
                            color: selected
                                ? AlphaColors.black
                                : AlphaColors.white,
                            weight: FontWeight.w700,
                          ),
                        ),
                        if (code.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            code,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AlphaType.body(
                              12,
                              color: selected
                                  ? AlphaColors.black
                                  : AlphaColors.mute,
                            ),
                          ),
                        ],
                      ],
                    );
                    if (photo.isEmpty) return identity;
                    return Row(
                      children: [
                        ChatAvatar(
                          name: name.isEmpty ? 'You' : name,
                          employeeId: code,
                          size: 36,
                          light: selected,
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: identity),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.item,
    required this.selected,
    required this.onTap,
    this.chat,
    this.activity = false,
  });

  final _Destination item;
  final bool selected;
  final VoidCallback onTap;
  final ChatDirectory? chat;
  final bool activity;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return Material(
      color: selected ? AlphaColors.white : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Icon(
                item.icon,
                size: 18,
                color: selected ? AlphaColors.black : AlphaColors.white,
              ),
              const SizedBox(width: 10),
              Text(
                item.label,
                style: AlphaType.body(
                  14,
                  color: selected ? AlphaColors.black : AlphaColors.white,
                  weight: FontWeight.w600,
                ),
              ),
              if (chat != null || activity) ...[
                const Spacer(),
                if (chat != null)
                  ListenableBuilder(
                    listenable: chat!,
                    builder: (context, _) {
                      return _CountBadge(
                        count: chat!.unreadCount,
                        selected: selected,
                      );
                    },
                  )
                else
                  _CountBadge(
                    count: session.activityUnread,
                    selected: selected,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count, required this.selected});

  final int count;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: selected ? AlphaColors.black : AlphaColors.white,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: AlphaType.body(
          11,
          color: selected ? AlphaColors.white : AlphaColors.black,
          weight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.items});

  final List<_Destination> items;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AlphaColors.black,
        border: Border(top: BorderSide(color: AlphaColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
          child: Row(
            children: [
              for (final item in items)
                Expanded(
                  child: item.tab == StudioTab.chat && session.chat != null
                      ? ListenableBuilder(
                          listenable: session.chat!,
                          builder: (context, _) => _BarItem(
                            item: item,
                            selected: session.tab == item.tab,
                            count: session.chat!.unreadCount,
                            onTap: () => session.selectTab(item.tab),
                          ),
                        )
                      : _BarItem(
                          item: item,
                          selected: session.tab == item.tab,
                          count: item.tab == StudioTab.activity
                              ? session.activityUnread
                              : 0,
                          onTap: () => session.selectTab(item.tab),
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BarItem extends StatelessWidget {
  const _BarItem({
    required this.item,
    required this.selected,
    required this.count,
    required this.onTap,
  });

  final _Destination item;
  final bool selected;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: AlphaMotion.press,
            width: 46,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? AlphaColors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Icon(
                  item.icon,
                  size: 18,
                  color: selected ? AlphaColors.black : AlphaColors.mist,
                ),
                if (count > 0)
                  Positioned(
                    top: -4,
                    right: -2,
                    child: _PhoneCount(count: count, selected: selected),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            item.label,
            style: AlphaType.body(
              11,
              color: selected ? AlphaColors.white : AlphaColors.mute,
              weight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _PhoneCount extends StatelessWidget {
  const _PhoneCount({required this.count, required this.selected});

  final int count;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: selected ? AlphaColors.black : AlphaColors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AlphaColors.black, width: 1.5),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: AlphaType.body(
          10,
          color: selected ? AlphaColors.white : AlphaColors.black,
          weight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _Destination {
  const _Destination(this.tab, this.label, this.icon);

  final StudioTab tab;
  final String label;
  final IconData icon;
}

List<_Destination> _items(SessionController session, {required bool desktop}) {
  final youLabel = _signedInLabel(session);
  final base = session.isAdmin
      ? [
          ..._adminDestinations.where((item) => item.tab != StudioTab.you),
          _Destination(StudioTab.you, youLabel, Icons.tune),
        ]
      : session.isCare
      ? [
          ..._careDestinations.where((item) => item.tab != StudioTab.you),
          _Destination(StudioTab.you, youLabel, Icons.person_outlined),
        ]
      : [
          ..._destinations.where((item) => item.tab != StudioTab.you),
          _Destination(StudioTab.you, youLabel, Icons.person_outlined),
        ];
  final items = [
    for (final item in base)
      if (desktop || item.tab != StudioTab.ai) item,
  ];
  items.insert(
    2,
    const _Destination(StudioTab.chat, 'Chat', Icons.chat_bubble_outline),
  );
  if (desktop && session.canOpenProjects) {
    final tasks = items.indexWhere((item) => item.tab == StudioTab.tasks);
    items.insert(
      tasks + 1,
      const _Destination(StudioTab.projects, 'Projects', Icons.folder_outlined),
    );
  }
  if (!desktop) {
    items.removeWhere(
      (item) =>
          item.tab == StudioTab.rating ||
          item.tab == StudioTab.time ||
          item.tab == StudioTab.projects,
    );
  }
  if (desktop) {
    items.removeWhere((item) => item.tab == StudioTab.you);
    items.add(
      const _Destination(StudioTab.tools, 'Tools', Icons.handyman_outlined),
    );
  }
  return items;
}

String _signedInLabel(SessionController session) {
  final account = session.account;
  final name = (account?.name.trim().isNotEmpty ?? false)
      ? account!.name.trim()
      : session.employee.name.trim();
  if (name.isEmpty) return 'You';
  final first = name.split(RegExp(r'\s+')).first;
  return first.isEmpty ? 'You' : first;
}

const _destinations = [
  _Destination(StudioTab.floor, 'Floor', Icons.circle_outlined),
  _Destination(StudioTab.tasks, 'Tasks', Icons.checklist),
  _Destination(StudioTab.time, 'Calendar', Icons.calendar_month),
  _Destination(StudioTab.rating, '360°', Icons.star_outline_rounded),
  _activityDestination,
  _aiDestination,
  _Destination(StudioTab.you, 'You', Icons.person_outlined),
];

const _careDestinations = [
  _Destination(StudioTab.floor, 'Punch', Icons.schedule),
  _Destination(StudioTab.tasks, 'Tasks', Icons.checklist),
  _Destination(StudioTab.time, 'Calendar', Icons.calendar_month),
  _Destination(StudioTab.rating, '360°', Icons.star_outline_rounded),
  _activityDestination,
  _aiDestination,
  _Destination(StudioTab.you, 'You', Icons.person_outlined),
];

const _adminDestinations = [
  _Destination(StudioTab.floor, 'Punch', Icons.schedule),
  _Destination(StudioTab.tasks, 'Tasks', Icons.checklist),
  _Destination(StudioTab.time, 'Calendar', Icons.calendar_month),
  _Destination(StudioTab.rating, '360°', Icons.star_outline_rounded),
  _activityDestination,
  _aiDestination,
  _Destination(StudioTab.you, 'You', Icons.tune),
];

const _aiDestination = _Destination(
  StudioTab.ai,
  'AI',
  Icons.auto_awesome_outlined,
);

const _activityDestination = _Destination(
  StudioTab.activity,
  'Activity',
  Icons.notifications_none,
);
