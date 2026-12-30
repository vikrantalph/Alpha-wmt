import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/firestore/project_directory.dart';
import '../../../data/firestore/project_task_directory.dart';
import '../../../data/firestore/task_chat_directory.dart';
import '../../../data/firestore/task_manager_directory.dart';
import '../../../data/notifications/task_chat_link.dart';
import '../../../data/notifications/task_notifications.dart';
import '../../core/session_scope.dart';
import '../../core/view_refresh.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/widgets/ai_markdown.dart';
import 'project_access.dart';
import 'project_task_form.dart';
import 'task_chat_panel.dart';
import 'task_manager_board.dart';

/// Task managers on screen, so a notification can reuse the top one.
final _openManagers = <_ProjectTaskManagerState>[];

/// Opens the chat behind a tapped mention notification.
Future<void> openTaskChatLink(BuildContext context, String link) async {
  if (!TaskChatLink.supported || link == TaskChatLink.showing) return;
  final top = _openManagers.isEmpty ? null : _openManagers.last;
  if (top != null &&
      taskChatLinkFor(top._task) == link &&
      (ModalRoute.of(top.context)?.isCurrent ?? false)) {
    await top._chatButton.currentState?.open();
    return;
  }
  final access = ProjectAccess(SessionScope.of(context));
  void tell(String text) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(text, style: AlphaType.body(14)),
      ),
    );
  }

  try {
    final tasks = await ProjectTaskDirectory.loadAll();
    final projects = await ProjectDirectory.loadProjects();
    final task = tasks
        .where((task) => taskChatLinkFor(task) == link)
        .firstOrNull;
    final project = task == null
        ? null
        : projects.where(task.belongsTo).firstOrNull;
    if (task == null || project == null) {
      tell('This task manager is no longer available.');
      return;
    }
    var allowed = access.visibleTasks(project, [task]).isNotEmpty;
    if (!allowed && access.canSeeTask(project, task)) {
      // People can also be added on the board itself.
      final people = taskChatPeople(
        project: project,
        task: task,
        columns: await TaskManagerDirectory.loadColumnTagEntries(task),
        items: await TaskManagerDirectory.loadFor(task),
      );
      allowed = people.any(
        (person) => person.id.trim().toUpperCase() == access.employeeId,
      );
    }
    if (!allowed) {
      tell('You no longer have access to this task manager.');
      return;
    }
    if (!context.mounted || link == TaskChatLink.showing) return;
    await openProjectTaskManager(
      context,
      project: project,
      task: task,
      canManage: access.canEdit(project),
      showChat: true,
    );
  } on Object {
    tell('The chat could not be opened. Please try again.');
  }
}

bool get _software {
  final platform = defaultTargetPlatform;
  return platform == TargetPlatform.macOS ||
      platform == TargetPlatform.windows;
}

/// Opens the task manager for [task] in a full-screen bottom sheet.
/// Returns true when the task was changed.
Future<bool> openProjectTaskManager(
  BuildContext context, {
  required ProjectRecord project,
  required ProjectTask task,
  required bool canManage,
  bool readOnly = false,
  bool showChat = false,
}) async {
  final changed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    // A phone sheet otherwise draws under the status bar.
    useSafeArea: !_software,
    backgroundColor: AlphaColors.black,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    constraints: const BoxConstraints.expand(),
    shape: const RoundedRectangleBorder(),
    builder: (context) => ProjectTaskManager(
      project: project,
      task: task,
      canManage: canManage && !readOnly,
      readOnly: readOnly,
      showChat: showChat,
    ),
  );
  return changed == true;
}

class ProjectTaskManager extends StatefulWidget {
  const ProjectTaskManager({
    super.key,
    required this.project,
    required this.task,
    required this.canManage,
    this.readOnly = false,
    this.showChat = false,
  });

  /// Opens Chats as soon as the task manager appears.
  final bool showChat;

  final ProjectRecord project;
  final ProjectTask task;
  final bool canManage;
  final bool readOnly;

  @override
  State<ProjectTaskManager> createState() => _ProjectTaskManagerState();
}

class _ProjectTaskManagerState extends State<ProjectTaskManager>
    with ReloadOnRefresh {
  late ProjectTask _task = widget.task;
  bool _changed = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _openManagers.add(this);
    if (widget.showChat) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _chatButton.currentState?.open();
      });
    }
  }

  @override
  void dispose() {
    _openManagers.remove(this);
    super.dispose();
  }

  final _chatButton = GlobalKey<TaskChatButtonState>();

  Future<void> _openChat() {
    final access = ProjectAccess(SessionScope.of(context));
    return openTaskChat(
      context,
      project: widget.project,
      task: _task,
      readOnly: widget.readOnly,
      author: ProjectTeamMember(
        id: access.session.account?.employeeId.trim() ?? '',
        name: access.employeeName,
      ),
    );
  }

  String _day(DateTime value) =>
      '${weekdayShort(value)}, ${value.day} ${monthShort(value)} ${value.year}';

  Future<void> _showInfo(ProjectTask task, int days, List<String> members) {
    return _showTaskDialog(
      context,
      title: 'Information',
      icon: Icons.info_outline,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _InfoCard(
            icon: Icons.play_arrow_outlined,
            label: 'START DATE',
            value: _day(task.startDate),
          ),
          const SizedBox(height: 10),
          _InfoCard(
            icon: Icons.flag_outlined,
            label: 'END DATE',
            value: _day(task.endDate),
          ),
          const SizedBox(height: 10),
          _InfoCard(
            icon: Icons.timelapse,
            label: 'DURATION',
            value: days == 1 ? '1 day' : '$days days',
          ),
          const SizedBox(height: 10),
          _InfoCard(
            icon: Icons.toggle_on_outlined,
            label: 'STATUS',
            value: task.statusLabel,
          ),
          const SizedBox(height: 14),
          _Section(
            title: 'Team members',
            icon: Icons.groups_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (members.isEmpty)
                  Text(
                    'No team members added.',
                    style: AlphaType.body(14, color: AlphaColors.mute),
                  ),
                if (members.isNotEmpty) ...[
                  Text(
                    'MEMBERS  ${members.length}',
                    style: AlphaType.mark(
                      10,
                      color: AlphaColors.mute,
                      tracking: 1.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final name in members)
                        _Chip(label: name, initials: true),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showDescription(ProjectTask task) {
    return _showTaskDialog(
      context,
      title: 'Description',
      icon: Icons.notes,
      child: task.description.trim().isEmpty
          ? Text(
              'No description yet.',
              style: AlphaType.body(15, height: 1.5, color: AlphaColors.mute),
            )
          : AiMarkdown(text: task.description.trim()),
    );
  }

  @override
  Future<void> reloadView() async {
    final tasks = await ProjectTaskDirectory.loadFor(widget.project);
    if (!mounted) return;
    for (final task in tasks) {
      final same = _task.id.isNotEmpty
          ? task.id == _task.id
          : task.heading == _task.heading && task.createdAt == _task.createdAt;
      if (!same) continue;
      setState(() => _task = task);
      break;
    }
  }

  Future<void> _edit() async {
    final saved = await openProjectTaskForm(
      context,
      widget.project,
      task: _task,
    );
    if (!saved || !mounted) return;
    _changed = true;
    final tasks = await ProjectTaskDirectory.loadFor(widget.project);
    if (!mounted) return;
    for (final task in tasks) {
      final same = _task.id.isNotEmpty
          ? task.id == _task.id
          : task.heading == _task.heading && task.createdAt == _task.createdAt;
      if (same) {
        setState(() => _task = task);
        break;
      }
    }
  }

  Future<void> _setActive(bool active) async {
    if (_saving || active == _task.active) return;
    final previous = _task;
    final updated = ProjectTask(
      id: previous.id,
      projectId: previous.projectId,
      project: previous.project,
      heading: previous.heading,
      startDate: previous.startDate,
      endDate: previous.endDate,
      description: previous.description,
      active: active,
      teams: previous.teams,
      members: previous.members,
      createdAt: previous.createdAt,
    );
    setState(() {
      _saving = true;
      _error = null;
      _task = updated;
    });
    try {
      await ProjectTaskDirectory.update(previous: previous, task: updated);
      if (!mounted) return;
      final session = SessionScope.of(context);
      final actorName = session.account?.name.trim() ?? '';
      TaskNotifications.send(
        people: updated.members,
        title: active ? 'Project task active' : 'Project task inactive',
        message:
            '${actorName.isEmpty ? 'Someone' : actorName} marked the project task “${updated.heading}” in ${updated.project} as ${active ? 'active' : 'inactive'}.',
        actorId: session.account?.employeeId.trim() ?? '',
      );
      setState(() {
        _saving = false;
        _changed = true;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _task = previous;
        _error = 'The status was not changed. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = _task;
    final days = task.endDate.difference(task.startDate).inDays + 1;
    final phone = !_software;
    final compactHeader = phone || MediaQuery.sizeOf(context).width < 620;
    final statusSwitch = SizedBox(
      width: phone ? double.infinity : 230,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: AlphaColors.panel,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AlphaColors.line),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth / 2;
            return Stack(
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  left: task.active ? 0 : width,
                  top: 0,
                  bottom: 0,
                  width: width,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AlphaColors.white,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: _StatusChoice(
                        label: 'Active',
                        icon: Icons.check_circle_outline,
                        selected: task.active,
                        onTap: _saving ? null : () => _setActive(true),
                      ),
                    ),
                    Expanded(
                      child: _StatusChoice(
                        label: 'Inactive',
                        icon: Icons.pause_circle_outline,
                        selected: !task.active,
                        onTap: _saving ? null : () => _setActive(false),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
    final members = [
      for (final member in task.members)
        if (member.name.trim().isNotEmpty) member.name.trim(),
    ];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        backgroundColor: AlphaColors.black,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  phone ? 16 : 20,
                  phone ? 8 : 12,
                  phone ? 12 : 20,
                  phone ? 8 : 12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        _RoundButton(
                          icon: Icons.keyboard_arrow_down,
                          tooltip: 'Close',
                          onTap: () => Navigator.of(context).pop(_changed),
                        ),
                        SizedBox(width: phone ? 10 : 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.project.name.toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AlphaType.mark(
                                  11,
                                  color: AlphaColors.mist,
                                  tracking: 2,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Task manager',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AlphaType.display(phone ? 24 : 32),
                              ),
                            ],
                          ),
                        ),
                        if (widget.canManage && !compactHeader) statusSwitch,
                        if (widget.canManage && !compactHeader && _saving) ...[
                          const SizedBox(width: 10),
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AlphaColors.white,
                            ),
                          ),
                        ],
                        if (widget.canManage && task.active) ...[
                          SizedBox(width: phone ? 8 : 12),
                          _RoundButton(
                            icon: Icons.edit_outlined,
                            tooltip: 'Edit task',
                            onTap: _saving ? null : _edit,
                          ),
                        ],
                        SizedBox(width: phone ? 8 : 12),
                        TaskChatButton(
                          key: _chatButton,
                          task: task,
                          employeeId:
                              SessionScope.of(context).account?.employeeId ??
                              '',
                          onOpen: _openChat,
                        ),
                      ],
                    ),
                    if (widget.canManage && compactHeader) ...[
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: statusSwitch,
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1, color: AlphaColors.line),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    phone ? 12 : 20,
                    phone ? 12 : 16,
                    phone ? 12 : 20,
                    phone ? 12 : 16,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: EdgeInsets.all(phone ? 16 : 22),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: AlphaColors.line),
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF1A1A1A), Color(0xFF080808)],
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: task.active
                                        ? AlphaColors.white
                                        : AlphaColors.ink,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Icon(
                                    Icons.task_alt,
                                    color: task.active
                                        ? AlphaColors.black
                                        : AlphaColors.mute,
                                  ),
                                ),
                                const Spacer(),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: task.active
                                        ? AlphaColors.white
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: task.active
                                          ? AlphaColors.white
                                          : AlphaColors.line,
                                    ),
                                  ),
                                  child: Text(
                                    task.statusLabel,
                                    style: AlphaType.body(
                                      12,
                                      weight: FontWeight.w700,
                                      color: task.active
                                          ? AlphaColors.black
                                          : AlphaColors.mute,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: phone ? 14 : 20),
                            Text(
                              'PROJECT TASK',
                              style: AlphaType.mark(
                                11,
                                color: AlphaColors.mist,
                                tracking: 2,
                              ),
                            ),
                            const SizedBox(height: 6),
                            AlphaDisplayText(
                              task.heading,
                              size: phone ? 26 : 38,
                              maxLines: phone ? 2 : 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            SizedBox(height: phone ? 12 : 18),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _OpenButton(
                                  icon: Icons.info_outline,
                                  label: 'Information',
                                  onTap: () => _showInfo(task, days, members),
                                ),
                                _OpenButton(
                                  icon: Icons.notes,
                                  label: 'Description',
                                  onTap: () => _showDescription(task),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: phone ? 10 : 14),
                      Expanded(
                        child: TaskManagerBoard(
                          key: ValueKey(
                            task.id.isEmpty ? task.heading : task.id,
                          ),
                          task: task,
                          project: widget.project,
                          canManage: widget.canManage && task.active,
                          inactive: !task.active,
                          readOnly: widget.readOnly,
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: AlphaType.body(13, color: AlphaColors.warning),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _showTaskDialog(
  BuildContext context, {
  required String title,
  required IconData icon,
  required Widget child,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black.withValues(alpha: 0.55),
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (context, animation, secondaryAnimation) {
      final size = MediaQuery.sizeOf(context);
      final phone = !_software;
      return Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          width: phone ? size.width : size.width / 2,
          height: size.height,
          child: Material(
            color: AlphaColors.black,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: phone
                    ? null
                    : const Border(left: BorderSide(color: AlphaColors.line)),
              ),
              child: SafeArea(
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
                            decoration: BoxDecoration(
                              color: AlphaColors.white,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              icon,
                              size: 20,
                              color: AlphaColors.black,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(title, style: AlphaType.display(30)),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(
                              Icons.close,
                              color: AlphaColors.white,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Divider(height: 1, color: AlphaColors.line),
                      const SizedBox(height: 16),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.only(right: 8),
                          child: child,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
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
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

class _OpenButton extends StatelessWidget {
  const _OpenButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.white,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: AlphaColors.black),
              const SizedBox(width: 7),
              Text(
                label,
                style: AlphaType.body(
                  13,
                  weight: FontWeight.w700,
                  color: AlphaColors.black,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.open_in_new, size: 13, color: AlphaColors.black),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: AlphaColors.panel,
        shape: const CircleBorder(side: BorderSide(color: AlphaColors.line)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, size: 22, color: AlphaColors.white),
          ),
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: AlphaColors.mist),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: AlphaType.mark(
                    10,
                    color: AlphaColors.mute,
                    tracking: 1.4,
                  ),
                ),
                const SizedBox(height: 4),
                Text(value, style: AlphaType.body(14, weight: FontWeight.w700)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: AlphaColors.mist),
              const SizedBox(width: 8),
              Text(title, style: AlphaType.body(17, weight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, this.initials = false});

  final String label;
  final bool initials;

  @override
  Widget build(BuildContext context) {
    final parts = label
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    final letters = parts.isEmpty
        ? '?'
        : parts.length == 1
        ? parts.first[0].toUpperCase()
        : '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    return Container(
      padding: EdgeInsets.fromLTRB(initials ? 4 : 10, 5, 12, 5),
      decoration: BoxDecoration(
        color: AlphaColors.ink,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (initials)
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: AlphaColors.white,
                shape: BoxShape.circle,
              ),
              child: Text(
                letters,
                style: AlphaType.body(
                  9,
                  weight: FontWeight.w700,
                  color: AlphaColors.black,
                ),
              ),
            ),
          const SizedBox(width: 7),
          Text(label, style: AlphaType.body(13, color: AlphaColors.mist)),
        ],
      ),
    );
  }
}

class _StatusChoice extends StatelessWidget {
  const _StatusChoice({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AlphaColors.black : AlphaColors.mist;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: Icon(
                  icon,
                  key: ValueKey(selected),
                  size: 17,
                  color: color,
                ),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  style: AlphaType.body(
                    14,
                    weight: FontWeight.w700,
                    color: color,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
