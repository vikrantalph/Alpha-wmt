import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../data/firestore/office_directory.dart';
import '../../../data/firestore/project_directory.dart';
import '../../../data/firestore/project_task_directory.dart';
import '../../../app_const.dart';
import '../../../data/firestore/task_manager_directory.dart';
import '../../../data/notifications/task_notifications.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import 'note_media_viewer.dart';

/// Drag-and-drop workflow board for the tasks inside one project task.
class TaskManagerBoard extends StatefulWidget {
  const TaskManagerBoard({
    super.key,
    required this.task,
    required this.project,
    required this.canManage,
    this.inactive = false,
    this.readOnly = false,
  });

  /// Team leads viewing a team task can see the board without changing it.
  final bool readOnly;

  final ProjectTask task;
  final ProjectRecord project;
  final bool canManage;

  /// An inactive project task does not allow adding or moving tasks.
  final bool inactive;

  @override
  State<TaskManagerBoard> createState() => _TaskManagerBoardState();
}

class _TaskManagerBoardState extends State<TaskManagerBoard> {
  List<TaskManagerItem> _items = const [];
  Map<TaskManagerStage, List<ProjectTeamMember>> _columnTags = const {};
  final Map<TaskManagerStage, String> _removedHandlerIds = {};

  bool _hasDefaultHandler(TaskManagerStage stage) =>
      stage == TaskManagerStage.clientServicing ||
      stage == TaskManagerStage.finalReview;

  String _removedHandlerFor(TaskManagerStage stage) =>
      _removedHandlerIds[stage] ?? '';
  bool _loading = true;
  String? _error;

  bool get _touch =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  String get _handlerId => widget.project.handledById.trim();

  bool _sameId(String left, String right) =>
      left.trim().toUpperCase() == right.trim().toUpperCase();

  ProjectTeamMember get _handler {
    final name = widget.project.handledByName.trim();
    return ProjectTeamMember(
      id: _handlerId,
      name: name.isEmpty ? _handlerId : name,
    );
  }

  bool _isHandler(ProjectTeamMember person) =>
      _handlerId.isNotEmpty && _sameId(person.id, _handlerId);

  List<ProjectTeamMember> _withHandler(
    TaskManagerStage stage,
    List<ProjectTeamMember> people,
  ) {
    if (_handlerId.isEmpty || _sameId(_removedHandlerFor(stage), _handlerId)) {
      return people;
    }
    if (people.any(_isHandler)) return people;
    return [_handler, ...people];
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await TaskManagerDirectory.loadFor(widget.task);
      final entries = await TaskManagerDirectory.loadColumnTagEntries(
        widget.task,
      );
      if (!mounted) return;
      final columnTags = <TaskManagerStage, List<ProjectTeamMember>>{
        for (final entry in entries) entry.stage: entry.people,
      };
      for (final entry in entries) {
        if (_hasDefaultHandler(entry.stage)) {
          _removedHandlerIds[entry.stage] = entry.removedHandlerId;
        }
      }
      for (final stage in const [
        TaskManagerStage.clientServicing,
        TaskManagerStage.finalReview,
      ]) {
        columnTags[stage] = _withHandler(stage, columnTags[stage] ?? const []);
      }
      setState(() {
        _items = items;
        _columnTags = columnTags;
        _loading = false;
        _error = null;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Tasks were not loaded.';
      });
    }
  }

  bool _taggedIn(TaskManagerStage stage) {
    final id = (SessionScope.of(context).account?.employeeId ?? '')
        .trim()
        .toUpperCase();
    if (id.isEmpty) return false;
    return (_columnTags[stage] ?? const <ProjectTeamMember>[]).any(
      (person) => person.id.trim().toUpperCase() == id,
    );
  }

  /// Managers can move every task. A person tagged on a department can move
  /// the tasks in that department.
  bool _canMoveFrom(TaskManagerStage stage) {
    if (widget.inactive || widget.readOnly) return false;
    if (widget.canManage) return true;
    return stage != TaskManagerStage.delivery && _taggedIn(stage);
  }

  bool _canMoveItem(TaskManagerItem item) => item.columns.any(_canMoveFrom);

  List<ProjectTeamMember> _departmentPeople(TaskManagerStage stage) {
    final seen = <String>{};
    return [
      for (final person in _columnTags[stage] ?? const <ProjectTeamMember>[])
        if (person.id.trim().isNotEmpty &&
            seen.add(person.id.trim().toUpperCase()))
          person,
    ];
  }

  /// Chooses who the moved task is assigned to in [stage].
  /// Returns null when the user cancels the choice.
  Future<List<ProjectTeamMember>?> _assigneesForMove(
    TaskManagerItem item,
    TaskManagerStage stage,
  ) async {
    if (stage == TaskManagerStage.delivery) return item.tagged;
    final people = _departmentPeople(stage);
    if (people.isEmpty) return item.tagged;
    if (people.length == 1 || stage == TaskManagerStage.finalReview) {
      return people;
    }
    final remembered = item.assignmentHistory[stage] ?? const [];
    if (remembered.isNotEmpty) {
      final available = {
        for (final person in people) person.id.trim().toUpperCase(),
      };
      final stillTagged = remembered.every(
        (person) => available.contains(person.id.trim().toUpperCase()),
      );
      if (stillTagged) {
        return [
          for (final person in people)
            if (remembered.any(
              (previous) =>
                  previous.id.trim().toUpperCase() ==
                  person.id.trim().toUpperCase(),
            ))
              person,
        ];
      }
    }
    final current = {
      for (final person in item.tagged) person.id.trim().toUpperCase(),
    };
    return showDialog<List<ProjectTeamMember>>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _TagPeopleDialog(
        stage: stage,
        members: people,
        selected: [
          for (final person in people)
            if (current.contains(person.id.trim().toUpperCase())) person,
        ],
        title: 'Assign people',
        requireSelection: true,
      ),
    );
  }

  Future<void> _move(TaskManagerItem item, TaskManagerStage stage) async {
    if (!_canMoveItem(item) || item.columns.contains(stage)) return;
    final assignees = await _assigneesForMove(item, stage);
    if (assignees == null || !mounted) return;
    final assignmentHistory = {
      ...item.assignmentHistory,
      if (item.tagged.isNotEmpty) item.columns.first: item.tagged,
      if (assignees.isNotEmpty && stage != TaskManagerStage.delivery)
        stage: assignees,
    };
    final moved = item.copyWith(
      tagged: assignees,
      assignmentHistory: assignmentHistory,
    );
    final previous = _items;
    setState(() {
      _items = [
        for (final entry in _items)
          if (entry.id == item.id)
            entry.copyWith(
              stage: stage,
              tagged: assignees,
              assignmentHistory: assignmentHistory,
              departments: entry.departments.isEmpty
                  ? entry.departments
                  : TaskManagerItem.departmentStages.contains(stage)
                  ? [stage]
                  : entry.departments,
            )
          else
            entry,
      ];
      _error = null;
    });
    try {
      final me = _currentUser();
      final assignedNames = [
        for (final person in assignees)
          person.name.trim().isEmpty ? person.id : person.name.trim(),
      ].join(', ');
      await TaskManagerDirectory.updateStage(
        moved,
        stage,
        history: TaskManagerHistory.forItem(
          item,
          action: 'moved',
          actorId: me.id,
          actorName: me.name,
          fromStage: item.columns.first,
          toStage: stage,
          detail: assignedNames.isEmpty ? '' : 'Assigned to $assignedNames',
        ),
      );
      final actor = me.name.trim().isEmpty ? 'Someone' : me.name.trim();
      TaskNotifications.send(
        people: [
          ...item.tagged,
          ...assignees,
          ...?_columnTags[item.columns.first],
          if (stage != TaskManagerStage.delivery) ...?_columnTags[stage],
        ],
        title: 'Task moved',
        message:
            '$actor moved “${item.title}” from ${taskManagerStageLabel(item.columns.first)} to ${taskManagerStageLabel(stage)}'
            '${assignedNames.isEmpty ? '.' : ' and assigned it to $assignedNames.'}',
        actorId: me.id,
      );
    } on Object {
      if (!mounted) return;
      setState(() {
        _items = previous;
        _error = 'The task was not moved. Please try again.';
      });
    }
  }

  Future<void> _tagColumn(TaskManagerStage stage) async {
    if (!widget.canManage ||
        widget.readOnly ||
        stage == TaskManagerStage.delivery) {
      return;
    }
    final isAdmin = SessionScope.of(context).isAdmin;
    final clientServicing = _hasDefaultHandler(stage);
    final removedForStage = _removedHandlerFor(stage);
    final lockHandler =
        clientServicing &&
        !isAdmin &&
        _handlerId.isNotEmpty &&
        !_sameId(removedForStage, _handlerId);
    final selected = await showDialog<List<ProjectTeamMember>>(
      context: context,
      builder: (context) => _TagPeopleDialog(
        stage: stage,
        members: widget.task.members,
        selected: _columnTags[stage] ?? const [],
        lockedId: lockHandler ? _handlerId : '',
      ),
    );
    if (selected == null || !mounted) return;
    var people = selected;
    var removedHandlerId = removedForStage;
    if (clientServicing && _handlerId.isNotEmpty) {
      final includesHandler = people.any(_isHandler);
      if (isAdmin) {
        removedHandlerId = includesHandler ? '' : _handlerId;
      } else if (!includesHandler && !_sameId(removedForStage, _handlerId)) {
        people = [_handler, ...people];
      }
    }
    final task = widget.task;
    final previouslyTagged = [...?_columnTags[stage]];
    try {
      await TaskManagerDirectory.saveColumnTags(
        TaskManagerColumnTags(
          projectTaskId: task.id,
          projectTask: task.heading,
          project: task.project,
          stage: stage,
          people: people,
          removedHandlerId: clientServicing ? removedHandlerId : '',
        ),
      );
      final me = _currentUser();
      final actor = me.name.trim().isEmpty ? 'Someone' : me.name.trim();
      final previousIds = {
        for (final person in previouslyTagged) person.id.trim().toUpperCase(),
      };
      final currentIds = {
        for (final person in people) person.id.trim().toUpperCase(),
      };
      final added = [
        for (final person in people)
          if (!previousIds.contains(person.id.trim().toUpperCase())) person,
      ];
      final removed = [
        for (final person in previouslyTagged)
          if (!currentIds.contains(person.id.trim().toUpperCase())) person,
      ];
      TaskNotifications.send(
        people: added,
        title: 'Tagged on ${taskManagerStageLabel(stage)}',
        message:
            '$actor tagged you in ${taskManagerStageLabel(stage)} for ${task.heading}.',
        actorId: me.id,
      );
      TaskNotifications.send(
        people: removed,
        title: 'Removed from ${taskManagerStageLabel(stage)}',
        message:
            '$actor removed you from ${taskManagerStageLabel(stage)} for ${task.heading}.',
        actorId: me.id,
      );
      if (!mounted) return;
      setState(() {
        if (clientServicing) _removedHandlerIds[stage] = removedHandlerId;
        _columnTags = {..._columnTags, stage: people};
        _error = null;
      });
    } on Object {
      if (!mounted) return;
      setState(() => _error = 'The tagged people were not saved.');
    }
  }

  bool get _canAdd => !widget.inactive && !widget.readOnly;

  /// Only an admin or the person handling the project can edit a task.
  bool get _canEdit {
    if (widget.inactive || widget.readOnly) return false;
    final session = SessionScope.of(context);
    if (session.isAdmin) return true;
    final handler = widget.project.handledById.trim().toUpperCase();
    final me = (session.account?.employeeId ?? '').trim().toUpperCase();
    return handler.isNotEmpty && handler == me;
  }

  Future<void> _edit(TaskManagerItem item) async {
    if (!_canEdit) return;
    final result = await showGeneralDialog<_NewTask>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.black.withValues(alpha: 0.55),
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (context, animation, secondaryAnimation) {
        final size = MediaQuery.sizeOf(context);
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: size.width < 720 ? size.width : size.width / 2,
            height: size.height,
            child: Material(
              color: AlphaColors.black,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  border: Border(left: BorderSide(color: AlphaColors.line)),
                ),
                child: SafeArea(
                  child: _AddItemDialog(
                    task: widget.task,
                    columnTags: _columnTags,
                    assignsDepartment: true,
                    editing: item,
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
    if (result == null || !mounted) return;
    final department = result.departments.first;
    final previousDepartment = item.departments.isNotEmpty
        ? item.departments.first
        : item.stage;
    final departmentChanged = department != previousDepartment;
    final updated = item.copyWith(
      title: result.task,
      startDate: result.from,
      endDate: result.to,
      priority: result.priority,
      departments: [department],
      stage: departmentChanged ? department : item.stage,
      tagged: result.assignees,
      assignmentHistory: {
        ...item.assignmentHistory,
        if (departmentChanged && item.tagged.isNotEmpty)
          item.columns.first: item.tagged,
        if (result.assignees.isNotEmpty) department: result.assignees,
      },
    );
    final me = _currentUser();
    try {
      await TaskManagerDirectory.updateItem(
        updated,
        history: TaskManagerHistory.forItem(
          updated,
          action: 'edited',
          actorId: me.id,
          actorName: me.name,
          toStage: updated.columns.first,
        ),
      );
      final actor = me.name.trim().isEmpty ? 'Someone' : me.name.trim();
      TaskNotifications.send(
        people: [
          ...item.tagged,
          ...updated.tagged,
          ...?_columnTags[item.columns.first],
          ...?_columnTags[updated.columns.first],
        ],
        title: 'Task updated',
        message:
            '$actor updated “${updated.title}” in ${taskManagerStageLabel(updated.columns.first)}'
            '${departmentChanged ? ', moved from ${taskManagerStageLabel(previousDepartment)}' : ''}.',
        actorId: me.id,
      );
      if (!mounted) return;
      setState(() {
        _items = [
          for (final entry in _items)
            if (entry.id == item.id &&
                (item.id.isNotEmpty ||
                    (entry.title == item.title &&
                        entry.createdAt == item.createdAt)))
              updated.copyWith(notes: entry.notes)
            else
              entry,
        ];
        _error = null;
      });
    } on Object {
      if (!mounted) return;
      setState(() => _error = 'The task was not updated. Please try again.');
    }
  }

  ProjectTeamMember _currentUser() {
    final session = SessionScope.of(context);
    final id = session.account?.employeeId.trim() ?? '';
    final accountName = session.account?.name.trim() ?? '';
    final employeeName = session.employee.name.trim();
    final name = accountName.isNotEmpty
        ? accountName
        : employeeName.isNotEmpty
        ? employeeName
        : id;
    return ProjectTeamMember(id: id, name: name);
  }

  Future<void> _openHistory() async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.black.withValues(alpha: 0.55),
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (context, animation, secondaryAnimation) {
        final size = MediaQuery.sizeOf(context);
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: size.width < 720 ? size.width : size.width / 2,
            height: size.height,
            child: Material(
              color: AlphaColors.black,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  border: Border(left: BorderSide(color: AlphaColors.line)),
                ),
                child: SafeArea(child: _HistoryPanel(task: widget.task)),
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

  Future<void> _openNotes(TaskManagerItem item) async {
    final me = _currentUser();
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.black.withValues(alpha: 0.55),
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (context, animation, secondaryAnimation) {
        final size = MediaQuery.sizeOf(context);
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: size.width < 720 ? size.width : size.width / 2,
            height: size.height,
            child: Material(
              color: AlphaColors.black,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  border: Border(left: BorderSide(color: AlphaColors.line)),
                ),
                child: SafeArea(
                  child: _NotesPanel(
                    item: item,
                    readOnly: widget.readOnly,
                    author: me,
                    onChanged: (notes) {
                      if (!mounted) return;
                      setState(() {
                        _items = [
                          for (final entry in _items)
                            if (entry.id == item.id &&
                                (item.id.isNotEmpty ||
                                    (entry.title == item.title &&
                                        entry.createdAt == item.createdAt)))
                              entry.copyWith(notes: notes)
                            else
                              entry,
                        ];
                      });
                    },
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

  Future<void> _add(TaskManagerStage stage) async {
    if (!_canAdd) return;
    const assignsDepartment = true;
    final result = await showGeneralDialog<_NewTask>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.black.withValues(alpha: 0.55),
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (context, animation, secondaryAnimation) {
        final size = MediaQuery.sizeOf(context);
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: size.width < 720 ? size.width : size.width / 2,
            height: size.height,
            child: Material(
              color: AlphaColors.black,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  border: Border(left: BorderSide(color: AlphaColors.line)),
                ),
                child: SafeArea(
                  child: _AddItemDialog(
                    task: widget.task,
                    columnTags: _columnTags,
                    assignsDepartment: assignsDepartment,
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
    if (result == null || !mounted) return;
    final task = widget.task;
    final me = _currentUser();
    final item = TaskManagerItem(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      projectTaskId: task.id,
      projectTask: task.heading,
      project: task.project,
      title: result.task,
      description: '',
      stage: result.departments.first,
      createdAt: DateTime.now(),
      startDate: result.from,
      endDate: result.to,
      departments: result.departments,
      priority: result.priority,
      tagged: result.assignees,
      assignmentHistory: {
        if (result.assignees.isNotEmpty)
          result.departments.first: result.assignees,
      },
      createdById: me.id,
      createdByName: me.name,
    );
    try {
      await TaskManagerDirectory.add(
        item,
        history: TaskManagerHistory.forItem(
          item,
          id: 'added-${item.id}',
          action: 'added',
          actorId: me.id,
          actorName: me.name,
          toStage: item.stage,
          detail: item.priority.isEmpty ? '' : '${item.priority} priority',
        ),
      );
      final actor = me.name.trim().isEmpty ? 'Someone' : me.name.trim();
      TaskNotifications.send(
        people: [...item.tagged, ...?_columnTags[item.columns.first]],
        title: 'Task assigned',
        message:
            '$actor added “${item.title}” in ${taskManagerStageLabel(item.columns.first)} for ${widget.task.heading}.',
        actorId: me.id,
      );
      if (!mounted) return;
      setState(() {
        _items = [..._items, item];
        _error = null;
      });
    } on Object {
      if (!mounted) return;
      setState(() => _error = 'The task was not added. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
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
              const Icon(
                Icons.view_kanban_outlined,
                size: 18,
                color: AlphaColors.mist,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Task board',
                  style: AlphaType.body(17, weight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: 'History',
                visualDensity: VisualDensity.compact,
                onPressed: _openHistory,
                icon: const Icon(
                  Icons.history,
                  size: 20,
                  color: AlphaColors.white,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '${_items.length} ${_items.length == 1 ? 'TASK' : 'TASKS'}',
                style: AlphaType.mark(
                  11,
                  color: AlphaColors.mute,
                  tracking: 1.2,
                ),
              ),
              if (_canAdd) ...[
                const SizedBox(width: 12),
                Material(
                  color: AlphaColors.white,
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => _add(TaskManagerStage.clientServicing),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.add,
                            size: 16,
                            color: AlphaColors.black,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Add task',
                            style: AlphaType.body(
                              13,
                              weight: FontWeight.w700,
                              color: AlphaColors.black,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (widget.inactive) ...[
            const SizedBox(height: 4),
            Text(
              'This task is inactive, so tasks cannot be added or moved.',
              style: AlphaType.body(12, color: AlphaColors.mute),
            ),
          ] else if (widget.readOnly) ...[
            const SizedBox(height: 4),
            Text(
              'Team tasks are view only.',
              style: AlphaType.body(12, color: AlphaColors.mute),
            ),
          ] else if (widget.canManage ||
              TaskManagerStage.values.any(_taggedIn)) ...[
            const SizedBox(height: 4),
            Text(
              _touch
                  ? 'Press and hold a task, then drag it to another column.'
                  : 'Drag a task to move it to another column.',
              style: AlphaType.body(12, color: AlphaColors.mute),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: AlphaType.body(13, color: AlphaColors.warning),
            ),
          ],
          const SizedBox(height: 14),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AlphaColors.white),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final count = TaskManagerStage.values.length;
                      final available =
                          (constraints.maxWidth - 10 * (count - 1)) / count;
                      final width = available < 220 ? 220.0 : available;
                      return ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: count,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (context, index) {
                          final stage = TaskManagerStage.values[index];
                          return SizedBox(
                            width: width,
                            child: _StageColumn(
                              stage: stage,
                              items: [
                                for (final item in _items)
                                  if (item.columns.contains(stage)) item,
                              ],
                              canManage: widget.canManage && !widget.readOnly,
                              canMove: _canMoveFrom(stage),
                              canMoveItem: _canMoveItem,
                              touch: _touch,
                              onMove: _move,
                              onAdd: () => _tagColumn(stage),
                              tagged: _columnTags[stage] ?? const [],
                              onNotes: _openNotes,
                              onEdit: _canEdit ? _edit : null,
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _StageColumn extends StatelessWidget {
  const _StageColumn({
    required this.stage,
    required this.items,
    required this.canManage,
    required this.canMove,
    required this.canMoveItem,
    required this.touch,
    required this.onMove,
    required this.onAdd,
    required this.tagged,
    required this.onNotes,
    this.onEdit,
  });

  final void Function(TaskManagerItem item) onNotes;
  final void Function(TaskManagerItem item)? onEdit;

  final TaskManagerStage stage;
  final List<TaskManagerItem> items;
  final bool canManage;
  final bool canMove;
  final bool Function(TaskManagerItem item) canMoveItem;
  final bool touch;
  final void Function(TaskManagerItem item, TaskManagerStage stage) onMove;
  final VoidCallback onAdd;
  final List<ProjectTeamMember> tagged;

  @override
  Widget build(BuildContext context) {
    return DragTarget<TaskManagerItem>(
      onWillAcceptWithDetails: (details) =>
          canMoveItem(details.data) && !details.data.columns.contains(stage),
      onAcceptWithDetails: (details) => onMove(details.data, stage),
      builder: (context, candidates, rejected) {
        final hovering = candidates.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: hovering ? const Color(0xFF1C1C1C) : AlphaColors.black,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: hovering ? AlphaColors.white : AlphaColors.line,
              width: hovering ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 6, 8),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: stage == TaskManagerStage.delivery
                            ? AlphaColors.white
                            : AlphaColors.mute,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        taskManagerStageLabel(stage).toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.mark(
                          11,
                          color: AlphaColors.mist,
                          tracking: 1.2,
                        ),
                      ),
                    ),
                    Text(
                      '${items.length}',
                      style: AlphaType.figures(12, color: AlphaColors.mute),
                    ),
                    if (canManage && stage != TaskManagerStage.delivery)
                      IconButton(
                        tooltip:
                            'Tag people in ${taskManagerStageLabel(stage)}',
                        visualDensity: VisualDensity.compact,
                        onPressed: onAdd,
                        icon: Text(
                          '@',
                          style: AlphaType.body(
                            18,
                            weight: FontWeight.w700,
                            color: AlphaColors.white,
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 8),
                  ],
                ),
              ),
              const Divider(height: 1, color: AlphaColors.line),
              if (tagged.isNotEmpty && stage != TaskManagerStage.delivery)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final person in tagged)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AlphaColors.ink,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AlphaColors.line),
                          ),
                          child: Text(
                            '@${person.name.trim().isEmpty ? person.id : person.name.trim()}',
                            style: AlphaType.body(11, color: AlphaColors.mist),
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Text(
                          hovering ? 'Drop here' : 'No tasks',
                          style: AlphaType.body(13, color: AlphaColors.mute),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(8),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final card = _ItemCard(
                            item: item,
                            onNotes: () => onNotes(item),
                            onEdit: onEdit == null ? null : () => onEdit!(item),
                          );
                          if (!canMove) return card;
                          final feedback = Material(
                            color: Colors.transparent,
                            child: SizedBox(
                              width: 210,
                              child: Opacity(opacity: 0.94, child: card),
                            ),
                          );
                          final ghost = Opacity(opacity: 0.3, child: card);
                          if (touch) {
                            return LongPressDraggable<TaskManagerItem>(
                              data: item,
                              feedback: feedback,
                              childWhenDragging: ghost,
                              child: card,
                            );
                          }
                          return Draggable<TaskManagerItem>(
                            data: item,
                            feedback: feedback,
                            childWhenDragging: ghost,
                            child: card,
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({required this.item, required this.onNotes, this.onEdit});

  final TaskManagerItem item;
  final VoidCallback onNotes;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF151515),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AlphaType.body(14, weight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 6),
              if (onEdit != null)
                IconButton(
                  tooltip: 'Edit task',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 26,
                    minHeight: 26,
                  ),
                  onPressed: onEdit,
                  icon: const Icon(
                    Icons.edit_outlined,
                    size: 16,
                    color: AlphaColors.white,
                  ),
                ),
              const Icon(
                Icons.drag_indicator,
                size: 16,
                color: AlphaColors.mute,
              ),
            ],
          ),
          if (item.startDate != null && item.endDate != null) ...[
            const SizedBox(height: 6),
            Text(
              '${item.startDate!.day} ${monthShort(item.startDate!)} – '
              '${item.endDate!.day} ${monthShort(item.endDate!)} ${item.endDate!.year}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AlphaType.body(12, color: AlphaColors.mute),
            ),
          ],
          if (item.departments.isNotEmpty || item.priority.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final department in item.departments.take(1))
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AlphaColors.ink,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AlphaColors.line),
                    ),
                    child: Text(
                      taskManagerStageLabel(department),
                      style: AlphaType.body(11, color: AlphaColors.mist),
                    ),
                  ),
                if (item.priority.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: item.priority == 'High'
                          ? AlphaColors.white
                          : AlphaColors.ink,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AlphaColors.line),
                    ),
                    child: Text(
                      '${item.priority} priority',
                      style: AlphaType.body(
                        11,
                        weight: FontWeight.w600,
                        color: item.priority == 'High'
                            ? AlphaColors.black
                            : AlphaColors.mist,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (item.description.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              item.description.trim().replaceAll(RegExp(r'\s+'), ' '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AlphaType.body(12, color: AlphaColors.mute),
            ),
          ],
          if (item.tagged.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final person in item.tagged)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AlphaColors.ink,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AlphaColors.line),
                    ),
                    child: Text(
                      '@${person.name.trim().isEmpty ? person.id : person.name.trim()}',
                      style: AlphaType.body(11, color: AlphaColors.mist),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: Material(
              color: AlphaColors.ink,
              borderRadius: BorderRadius.circular(999),
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: onNotes,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AlphaColors.line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.sticky_note_2_outlined,
                        size: 14,
                        color: AlphaColors.mist,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        item.notes.isEmpty
                            ? 'Notes'
                            : 'Notes · ${item.notes.length}',
                        style: AlphaType.body(11, color: AlphaColors.mist),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryPanel extends StatefulWidget {
  const _HistoryPanel({required this.task});

  final ProjectTask task;

  @override
  State<_HistoryPanel> createState() => _HistoryPanelState();
}

class _HistoryPanelState extends State<_HistoryPanel> {
  List<TaskManagerHistory> _history = const [];
  bool _loading = true;
  String? _error;
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final history = await TaskManagerDirectory.loadHistory(widget.task);
      if (!mounted) return;
      setState(() {
        _history = history;
        _loading = false;
        _error = null;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'History was not loaded.';
      });
    }
  }

  String _when(DateTime? value) {
    if (value == null) return '';
    final local = value.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour < 12 ? 'AM' : 'PM';
    return '${local.day} ${monthShort(local)} ${local.year}, $hour:$minute $period';
  }

  String _actor(TaskManagerHistory entry) {
    final name = entry.actorName.trim();
    if (name.isNotEmpty) return name;
    if (entry.actorId.trim().isNotEmpty) return entry.actorId.trim();
    return 'Someone';
  }

  String _action(TaskManagerHistory entry) {
    final actor = _actor(entry);
    return switch (entry.action) {
      'moved' =>
        '$actor moved this task from '
            '${entry.fromStage == null ? 'another column' : taskManagerStageLabel(entry.fromStage!)} '
            'to ${entry.toStage == null ? 'another column' : taskManagerStageLabel(entry.toStage!)}',
      'note' => '$actor added a note',
      'edited' => '$actor edited this task',
      _ =>
        entry.toStage == null
            ? '$actor added this task'
            : '$actor added this task in ${taskManagerStageLabel(entry.toStage!)}',
    };
  }

  IconData _icon(String action) => switch (action) {
    'moved' => Icons.swap_horiz,
    'note' => Icons.sticky_note_2_outlined,
    'edited' => Icons.edit_outlined,
    _ => Icons.add_task,
  };

  @override
  Widget build(BuildContext context) {
    final visible = [
      for (final entry in _history)
        if (_filter == 'all' || entry.action == _filter) entry,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.task.heading.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.mark(
                        11,
                        color: AlphaColors.mist,
                        tracking: 2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('History', style: AlphaType.display(30)),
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
        ),
        const Divider(height: 1, color: AlphaColors.line),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in const [
                ('all', 'All'),
                ('added', 'Added tasks'),
                ('moved', 'Moved'),
                ('note', 'Notes'),
              ])
                ChoiceChip(
                  label: Text(option.$2),
                  selected: _filter == option.$1,
                  selectedColor: AlphaColors.white,
                  backgroundColor: AlphaColors.ink,
                  checkmarkColor: AlphaColors.black,
                  labelStyle: AlphaType.body(
                    12,
                    weight: FontWeight.w600,
                    color: _filter == option.$1
                        ? AlphaColors.black
                        : AlphaColors.white,
                  ),
                  side: BorderSide(
                    color: _filter == option.$1
                        ? AlphaColors.white
                        : AlphaColors.line,
                  ),
                  onSelected: (_) => setState(() => _filter = option.$1),
                ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(
                  child: CircularProgressIndicator(color: AlphaColors.white),
                )
              : _error != null
              ? Center(
                  child: Text(
                    _error!,
                    style: AlphaType.body(14, color: AlphaColors.warning),
                  ),
                )
              : visible.isEmpty
              ? Center(
                  child: Text(
                    'No history yet.',
                    style: AlphaType.body(14, color: AlphaColors.mute),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(24, 14, 24, 24),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final entry = visible[index];
                    final when = _when(entry.createdAt);
                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AlphaColors.panel,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AlphaColors.line),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: AlphaColors.ink,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AlphaColors.line),
                            ),
                            child: Icon(
                              _icon(entry.action),
                              size: 17,
                              color: AlphaColors.white,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.taskTitle.replaceAll(
                                    RegExp(r'\s+'),
                                    ' ',
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AlphaType.body(
                                    14,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _action(entry),
                                  style: AlphaType.body(
                                    13,
                                    color: AlphaColors.mist,
                                    height: 1.4,
                                  ),
                                ),
                                if (entry.detail.trim().isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    entry.detail.trim(),
                                    maxLines: 4,
                                    overflow: TextOverflow.ellipsis,
                                    style: AlphaType.body(
                                      12,
                                      color: AlphaColors.mute,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                                if (when.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    when,
                                    style: AlphaType.body(
                                      11,
                                      color: AlphaColors.mute,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _NotesPanel extends StatefulWidget {
  const _NotesPanel({
    required this.item,
    required this.author,
    required this.onChanged,
    this.readOnly = false,
  });

  final bool readOnly;
  final TaskManagerItem item;
  final ProjectTeamMember author;
  final ValueChanged<List<TaskManagerNote>> onChanged;

  @override
  State<_NotesPanel> createState() => _NotesPanelState();
}

class _NotesPanelState extends State<_NotesPanel> {
  final _note = TextEditingController();
  late List<TaskManagerNote> _notes = widget.item.notes;
  final List<PlatformFile> _pending = [];
  final Map<String, double> _progress = {};
  bool _saving = false;
  String? _error;

  Future<void> _pickFiles() async {
    if (_saving) return;
    try {
      final picked = await FilePicker.pickFiles();
      if (!mounted || picked.isEmpty) return;
      final tooLarge = <String>[];
      setState(() {
        _error = null;
        for (final file in picked) {
          final size = file.lengthSync() ?? 0;
          if (size > ProjectDirectory.maxFileBytes) {
            tooLarge.add(file.name);
            continue;
          }
          if (_pending.any(
            (item) => item.name == file.name && item.path == file.path,
          )) {
            continue;
          }
          _pending.add(file);
        }
        if (tooLarge.isNotEmpty) {
          _error = '${tooLarge.join(', ')} is larger than 1 GB.';
        }
      });
    } on Object {
      if (mounted) setState(() => _error = 'Files could not be selected.');
    }
  }

  Future<void> _openFile(TaskManagerNoteFile file) async {
    if (file.isImage || file.isVideo || file.isAudio) {
      await showNoteMediaViewer(context, file);
      return;
    }
    final uri = Uri.tryParse(file.url);
    if (uri == null) return;
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        setState(() => _error = '${file.name} could not be opened.');
      }
    } on Object {
      if (mounted) setState(() => _error = '${file.name} could not be opened.');
    }
  }

  IconData _fileIcon(TaskManagerNoteFile file) {
    if (file.isImage) return Icons.image_outlined;
    if (file.isAudio) return Icons.audiotrack_outlined;
    if (file.isVideo) return Icons.videocam_outlined;
    return Icons.insert_drive_file_outlined;
  }

  Widget _attachment(TaskManagerNoteFile file) {
    if (file.isImage) {
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _openFile(file),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 180,
            height: 240,
            decoration: BoxDecoration(
              color: AlphaColors.black,
              border: Border.all(color: AlphaColors.line),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Image.network(
              file.url,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stack) => Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  file.name,
                  style: AlphaType.body(13, color: AlphaColors.mist),
                ),
              ),
              loadingBuilder: (context, child, progress) => progress == null
                  ? child
                  : const SizedBox(
                      height: 120,
                      child: Center(
                        child: CircularProgressIndicator(
                          color: AlphaColors.white,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      width: 240,
      child: Material(
        color: AlphaColors.ink,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openFile(file),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AlphaColors.line),
            ),
            child: Row(
              children: [
                Icon(_fileIcon(file), size: 20, color: AlphaColors.white),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(13, weight: FontWeight.w600),
                      ),
                      Text(
                        file.isAudio
                            ? 'Audio · tap to play'
                            : file.isVideo
                            ? 'Video · tap to open'
                            : 'Tap to open',
                        style: AlphaType.body(11, color: AlphaColors.mute),
                      ),
                    ],
                  ),
                ),
                Icon(
                  file.isImage || file.isVideo || file.isAudio
                      ? Icons.open_in_full
                      : Icons.open_in_new,
                  size: 16,
                  color: AlphaColors.mute,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  String _when(DateTime? value) {
    if (value == null) return '';
    final local = value.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour < 12 ? 'AM' : 'PM';
    return '${local.day} ${monthShort(local)} ${local.year}, $hour:$minute $period';
  }

  Future<void> _add() async {
    if (_saving) return;
    final text = _note.text.trim();
    if (text.isEmpty && _pending.isEmpty) {
      setState(() => _error = 'Write a note or attach a file.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _progress.clear();
    });
    final noteId = DateTime.now().microsecondsSinceEpoch.toString();
    try {
      final files = <TaskManagerNoteFile>[];
      final folder = widget.item.id.isEmpty ? noteId : widget.item.id;
      for (final file in _pending) {
        final size = file.lengthSync() ?? await file.length() ?? 0;
        final saved = await ProjectDirectory.uploadFile(
          projectId: 'note-$folder',
          name: file.name,
          path: file.path,
          stream: file.readAsByteStream,
          size: size,
          onProgress: (progress) {
            if (!mounted) return;
            setState(() => _progress[file.name] = progress);
          },
        );
        files.add(
          TaskManagerNoteFile(
            name: saved.name,
            url: saved.url,
            size: saved.size,
          ),
        );
      }
      final note = TaskManagerNote(
        id: noteId,
        text: text,
        authorId: widget.author.id,
        authorName: widget.author.name,
        createdAt: DateTime.now(),
        files: files,
      );
      final notes = await TaskManagerDirectory.addNote(
        widget.item,
        note,
        history: TaskManagerHistory.forItem(
          widget.item,
          id: 'note-${widget.item.id}-${note.id}',
          action: 'note',
          actorId: note.authorId,
          actorName: note.authorName,
          detail: [
            if (note.text.isNotEmpty) note.text,
            if (files.isNotEmpty)
              'Attached: ${files.map((file) => file.name).join(', ')}',
          ].join('\n'),
        ),
      );
      final actor = note.authorName.trim().isEmpty
          ? 'Someone'
          : note.authorName.trim();
      final preview = note.text.trim().isNotEmpty
          ? note.text.trim()
          : files.map((file) => file.name).join(', ');
      TaskNotifications.send(
        people: [
          ...widget.item.tagged,
          for (final people in widget.item.assignmentHistory.values) ...people,
        ],
        title: 'New note',
        message: '$actor added a note on “${widget.item.title}”: $preview',
        actorId: note.authorId,
      );
      if (!mounted) return;
      _note.clear();
      setState(() {
        _notes = notes;
        _pending.clear();
        _progress.clear();
        _saving = false;
      });
      widget.onChanged(notes);
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'The note was not added. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'NOTES',
                      style: AlphaType.mark(
                        11,
                        color: AlphaColors.mist,
                        tracking: 2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.display(28),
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
        ),
        const Divider(height: 1, color: AlphaColors.line),
        Expanded(
          child: _notes.isEmpty
              ? Center(
                  child: Text(
                    'No notes yet.',
                    style: AlphaType.body(14, color: AlphaColors.mute),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(24, 18, 24, 18),
                  itemCount: _notes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final note = _notes[index];
                    final author = note.authorName.trim().isEmpty
                        ? note.authorId
                        : note.authorName.trim();
                    final when = _when(note.createdAt);
                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AlphaColors.panel,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AlphaColors.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  author.isEmpty ? 'Note' : author,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AlphaType.body(
                                    13,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (when.isNotEmpty)
                                Text(
                                  when,
                                  style: AlphaType.body(
                                    11,
                                    color: AlphaColors.mute,
                                  ),
                                ),
                            ],
                          ),
                          if (note.text.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            SelectableText(
                              note.text,
                              style: AlphaType.body(14, height: 1.45),
                            ),
                          ],
                          if (note.files.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                for (final file in note.files)
                                  _attachment(file),
                              ],
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
        ),
        if (!widget.readOnly) ...[
          const Divider(height: 1, color: AlphaColors.line),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _note,
                  enabled: !_saving,
                  minLines: 2,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  style: AlphaType.body(14),
                  decoration: const InputDecoration(
                    hintText: 'Write a note',
                    alignLabelWithHint: true,
                  ),
                ),
                if (_pending.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 160),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final file in _pending)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                              decoration: BoxDecoration(
                                color: AlphaColors.ink,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AlphaColors.line),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        _fileIcon(
                                          TaskManagerNoteFile(
                                            name: file.name,
                                            url: '',
                                          ),
                                        ),
                                        size: 18,
                                        color: AlphaColors.mist,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          file.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AlphaType.body(13),
                                        ),
                                      ),
                                      if (_saving &&
                                          _progress.containsKey(file.name))
                                        Text(
                                          '${((_progress[file.name] ?? 0) * 100).round()}%',
                                          style: AlphaType.body(
                                            11,
                                            color: AlphaColors.mute,
                                          ),
                                        ),
                                      IconButton(
                                        tooltip: 'Remove',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: _saving
                                            ? null
                                            : () => setState(
                                                () => _pending.remove(file),
                                              ),
                                        icon: const Icon(
                                          Icons.close,
                                          size: 16,
                                          color: AlphaColors.mist,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (_saving &&
                                      _progress.containsKey(file.name))
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        right: 8,
                                        bottom: 4,
                                      ),
                                      child: LinearProgressIndicator(
                                        value: _progress[file.name],
                                        color: AlphaColors.white,
                                        backgroundColor: AlphaColors.line,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: AlphaType.body(13, color: AlphaColors.warning),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Material(
                      color: AlphaColors.ink,
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: _saving ? null : _pickFiles,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AlphaColors.line),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.attach_file,
                                size: 16,
                                color: AlphaColors.white,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Attach image, audio, or file',
                                style: AlphaType.body(
                                  13,
                                  weight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    Material(
                      color: AlphaColors.white,
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: _saving ? null : _add,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 12,
                          ),
                          child: Text(
                            _saving ? 'ADDING...' : 'ADD NOTE',
                            style: AlphaType.mark(
                              12,
                              color: AlphaColors.black,
                              tracking: 1.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _NewTask {
  const _NewTask({
    required this.task,
    required this.from,
    required this.to,
    required this.departments,
    required this.priority,
    this.assignees = const [],
  });

  final String task;
  final DateTime from;
  final DateTime to;
  final List<TaskManagerStage> departments;
  final String priority;
  final List<ProjectTeamMember> assignees;
}

class _AddItemDialog extends StatefulWidget {
  const _AddItemDialog({
    required this.task,
    required this.columnTags,
    required this.assignsDepartment,
    this.editing,
  });

  /// Task being edited. Empty when a new task is being added.
  final TaskManagerItem? editing;

  final ProjectTask task;
  final Map<TaskManagerStage, List<ProjectTeamMember>> columnTags;

  /// Every user assigns the task to people tagged on the selected department.
  final bool assignsDepartment;

  @override
  State<_AddItemDialog> createState() => _AddItemDialogState();
}

class _AddItemDialogState extends State<_AddItemDialog> {
  final _task = TextEditingController();
  late final DateTime _rangeStart = dateOnly(widget.task.startDate);
  late final DateTime _rangeEnd =
      dateOnly(widget.task.endDate).isBefore(dateOnly(widget.task.startDate))
      ? dateOnly(widget.task.startDate)
      : dateOnly(widget.task.endDate);
  late DateTime _from = _rangeStart;
  late DateTime _to = _rangeEnd;
  TaskManagerStage? _department;
  String? _priority;
  String? _assigneeId;

  List<ProjectTeamMember> _peopleFor(TaskManagerStage? department) {
    if (!widget.assignsDepartment || department == null) return const [];
    final seen = <String>{};
    return [
      for (final person in widget.columnTags[department] ?? const [])
        if (person.id.trim().isNotEmpty &&
            seen.add(person.id.trim().toUpperCase()))
          person,
    ];
  }

  String _personName(ProjectTeamMember person) =>
      person.name.trim().isEmpty ? person.id : person.name.trim();

  static const _priorityOptions = ['Low', 'Medium', 'High'];
  String? _error;

  static const _departmentOptions = [
    TaskManagerStage.clientServicing,
    TaskManagerStage.designing,
    TaskManagerStage.tech,
    TaskManagerStage.internalTesting,
  ];

  @override
  void initState() {
    super.initState();
    final item = widget.editing;
    if (item == null) return;
    _task.text = item.title;
    if (item.startDate != null) {
      final start = dateOnly(item.startDate!);
      if (!start.isBefore(_rangeStart) && !start.isAfter(_rangeEnd)) {
        _from = start;
      }
    }
    if (item.endDate != null) {
      final end = dateOnly(item.endDate!);
      if (!end.isBefore(_from) && !end.isAfter(_rangeEnd)) _to = end;
    }
    final department = item.departments.isNotEmpty
        ? item.departments.first
        : item.stage;
    if (_departmentOptions.contains(department)) {
      _department = department;
    }
    if (_priorityOptions.contains(item.priority)) _priority = item.priority;
    final people = _peopleFor(_department);
    for (final person in item.tagged) {
      if (people.any((candidate) => candidate.id == person.id)) {
        _assigneeId = person.id;
        break;
      }
    }
  }

  @override
  void dispose() {
    _task.dispose();
    super.dispose();
  }

  String _day(DateTime value) =>
      '${value.day} ${monthShort(value)} ${value.year}';

  Future<void> _pickDate({required bool from}) async {
    final first = from ? _rangeStart : _from;
    final last = _rangeEnd;
    var initial = from ? _from : _to;
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      helpText: from ? 'FROM' : 'TO',
      builder: (context, child) {
        return Theme(
          data: ThemeData.dark().copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AlphaColors.white,
              onPrimary: AlphaColors.black,
              surface: AlphaColors.ink,
              onSurface: AlphaColors.white,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
    if (picked == null || !mounted) return;
    final day = dateOnly(picked);
    setState(() {
      if (from) {
        _from = day;
        if (_to.isBefore(day)) _to = day;
      } else {
        _to = day;
      }
      _error = null;
    });
  }

  void _submit() {
    final task = _task.text.trim();
    if (task.isEmpty) {
      setState(() => _error = 'Enter the task.');
      return;
    }
    if (_from.isBefore(_rangeStart) ||
        _to.isAfter(_rangeEnd) ||
        _to.isBefore(_from)) {
      setState(
        () => _error =
            'Choose a duration between ${_day(_rangeStart)} and ${_day(_rangeEnd)}.',
      );
      return;
    }
    final department = _department;
    if (department == null) {
      setState(() => _error = 'Tag one department.');
      return;
    }
    final editing = widget.editing;
    final keepsDepartment =
        editing != null &&
        (editing.departments.isNotEmpty
                ? editing.departments.first
                : editing.stage) ==
            department;
    if (widget.assignsDepartment &&
        _peopleFor(department).isEmpty &&
        !keepsDepartment) {
      setState(
        () => _error =
            'No one is tagged in ${taskManagerStageLabel(department)}.',
      );
      return;
    }
    final priority = _priority;
    if (priority == null) {
      setState(() => _error = 'Choose a priority.');
      return;
    }
    final people = _peopleFor(department);
    var assignees = <ProjectTeamMember>[
      if (people.isEmpty && keepsDepartment) ...editing.tagged,
    ];
    if (people.length == 1) {
      assignees = people;
    } else if (people.length > 1) {
      final chosen = [
        for (final person in people)
          if (person.id == _assigneeId) person,
      ];
      if (chosen.isEmpty) {
        setState(() => _error = 'Choose who to assign this task to.');
        return;
      }
      assignees = chosen;
    }
    Navigator.of(context).pop(
      _NewTask(
        task: task,
        from: _from,
        to: _to,
        departments: [department],
        priority: priority,
        assignees: assignees,
      ),
    );
  }

  List<Widget> _assignment() {
    final people = _peopleFor(_department);
    if (people.isEmpty) return const [];
    if (people.length == 1) {
      return [
        const SizedBox(height: 12),
        Row(
          children: [
            const Icon(Icons.person_outline, size: 16, color: AlphaColors.mist),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Assigned to @${_personName(people.first)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AlphaType.body(13, color: AlphaColors.mist),
              ),
            ),
          ],
        ),
      ];
    }
    return [
      const SizedBox(height: 24),
      _section('ASSIGN TO'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final person in people)
            ChoiceChip(
              label: Text('@${_personName(person)}'),
              labelStyle: AlphaType.body(
                13,
                weight: FontWeight.w600,
                color: _assigneeId == person.id
                    ? AlphaColors.black
                    : AlphaColors.white,
              ),
              selected: _assigneeId == person.id,
              selectedColor: AlphaColors.white,
              backgroundColor: AlphaColors.ink,
              checkmarkColor: AlphaColors.black,
              side: BorderSide(
                color: _assigneeId == person.id
                    ? AlphaColors.white
                    : AlphaColors.line,
              ),
              onSelected: (selected) => setState(() {
                _assigneeId = selected ? person.id : null;
                _error = null;
              }),
            ),
        ],
      ),
    ];
  }

  Widget _section(String label) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      label,
      style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.4),
    ),
  );

  Widget _dateButton({
    required String label,
    required DateTime value,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: Material(
        color: AlphaColors.ink,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AlphaColors.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: AlphaType.mark(
                    10,
                    color: AlphaColors.mute,
                    tracking: 1.2,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(
                      Icons.calendar_today_outlined,
                      size: 15,
                      color: AlphaColors.mist,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _day(value),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(14, weight: FontWeight.w600),
                      ),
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

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TASK BOARD',
                      style: AlphaType.mark(
                        11,
                        color: AlphaColors.mist,
                        tracking: 2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.editing == null ? 'Add task' : 'Edit task',
                      style: AlphaType.display(30),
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
        ),
        const Divider(height: 1, color: AlphaColors.line),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
            children: [
              _section('TASK'),
              TextField(
                controller: _task,
                autofocus: true,
                minLines: 5,
                maxLines: 10,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.sentences,
                style: AlphaType.body(15),
                decoration: const InputDecoration(
                  hintText: 'Write the task',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 24),
              _section('DURATION'),
              Text(
                'Project task range: ${_day(_rangeStart)} – ${_day(_rangeEnd)}',
                style: AlphaType.body(12, color: AlphaColors.mute),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _dateButton(
                    label: 'FROM',
                    value: _from,
                    onTap: () => _pickDate(from: true),
                  ),
                  const SizedBox(width: 12),
                  _dateButton(
                    label: 'TO',
                    value: _to,
                    onTap: () => _pickDate(from: false),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              _section('TAG DEPARTMENT'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final department in _departmentOptions)
                    Builder(
                      builder: (context) {
                        final currentDepartment =
                            widget.editing != null &&
                            (widget.editing!.departments.isNotEmpty
                                    ? widget.editing!.departments.first
                                    : widget.editing!.stage) ==
                                department;
                        final unavailable =
                            widget.assignsDepartment &&
                            _peopleFor(department).isEmpty &&
                            !currentDepartment;
                        final chip = FilterChip(
                          label: Text(taskManagerStageLabel(department)),
                          labelStyle: AlphaType.body(
                            13,
                            weight: FontWeight.w600,
                            color: _department == department
                                ? AlphaColors.black
                                : AlphaColors.white,
                          ),
                          selected: _department == department,
                          selectedColor: AlphaColors.white,
                          backgroundColor: AlphaColors.ink,
                          disabledColor: AlphaColors.ink,
                          checkmarkColor: AlphaColors.black,
                          side: BorderSide(
                            color: _department == department
                                ? AlphaColors.white
                                : AlphaColors.line,
                          ),
                          onSelected: unavailable
                              ? null
                              : (selected) => setState(() {
                                  _department = selected ? department : null;
                                  _assigneeId = null;
                                  _error = null;
                                }),
                        );
                        if (!unavailable) return chip;
                        return Tooltip(
                          message:
                              'No one is tagged in ${taskManagerStageLabel(department)}',
                          child: Opacity(opacity: 0.35, child: chip),
                        );
                      },
                    ),
                ],
              ),
              if (widget.assignsDepartment && _department != null)
                ..._assignment(),
              const SizedBox(height: 24),
              _section('PRIORITY'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final priority in _priorityOptions)
                    ChoiceChip(
                      label: Text(priority),
                      labelStyle: AlphaType.body(
                        13,
                        weight: FontWeight.w600,
                        color: _priority == priority
                            ? AlphaColors.black
                            : AlphaColors.white,
                      ),
                      selected: _priority == priority,
                      selectedColor: AlphaColors.white,
                      backgroundColor: AlphaColors.ink,
                      checkmarkColor: AlphaColors.black,
                      side: BorderSide(
                        color: _priority == priority
                            ? AlphaColors.white
                            : AlphaColors.line,
                      ),
                      onSelected: (selected) => setState(() {
                        _priority = selected ? priority : null;
                        _error = null;
                      }),
                    ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(
                  _error!,
                  style: AlphaType.body(13, color: AlphaColors.warning),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1, color: AlphaColors.line),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 18),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  'CANCEL',
                  style: AlphaType.mark(12, color: AlphaColors.mist),
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: AlphaColors.white,
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: _submit,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 12,
                    ),
                    child: Text(
                      widget.editing == null ? 'ADD TASK' : 'SAVE',
                      style: AlphaType.mark(
                        12,
                        color: AlphaColors.black,
                        tracking: 1.2,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Chooses the people tagged on one column. It does not add a task.
class _TagPeopleDialog extends StatefulWidget {
  const _TagPeopleDialog({
    required this.stage,
    required this.members,
    required this.selected,
    this.lockedId = '',
    this.title = 'Tag people',
    this.requireSelection = false,
  });

  final String title;
  final bool requireSelection;

  final TaskManagerStage stage;
  final List<ProjectTeamMember> members;
  final List<ProjectTeamMember> selected;

  /// This person stays selected unless an admin removes them.
  final String lockedId;

  @override
  State<_TagPeopleDialog> createState() => _TagPeopleDialogState();
}

class _TagPeopleDialogState extends State<_TagPeopleDialog> {
  late final Map<String, ProjectTeamMember> _selected = {
    for (final person in widget.selected) person.id: person,
  };
  List<ProjectTeamMember> _people = const [];
  String _search = '';
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _people = widget.members;
    if (_people.isEmpty) _loadPeople();
  }

  Future<void> _loadPeople() async {
    setState(() => _loading = true);
    final people = await OfficeDirectory.people();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _people = [
        for (final person in people ?? const <OfficePerson>[])
          if (!person.blocked && !AppConst.isAdmin(person.employeeId))
            ProjectTeamMember(
              id: person.employeeId,
              name: person.name.trim().isEmpty
                  ? person.employeeId
                  : person.name.trim(),
            ),
      ];
    });
  }

  String _nameOf(ProjectTeamMember person) =>
      person.name.trim().isEmpty ? person.id : person.name.trim();

  bool _locked(ProjectTeamMember person) {
    final locked = widget.lockedId.trim().toUpperCase();
    return locked.isNotEmpty && person.id.trim().toUpperCase() == locked;
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.trim().toLowerCase();
    final matches = [
      for (final person in [
        ..._people,
        for (final selected in _selected.values)
          if (!_people.any(
            (person) =>
                person.id.trim().toUpperCase() ==
                selected.id.trim().toUpperCase(),
          ))
            selected,
      ])
        if (query.isEmpty ||
            _nameOf(person).toLowerCase().contains(query) ||
            person.id.toLowerCase().contains(query))
          person,
    ];
    return Dialog(
      backgroundColor: AlphaColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                taskManagerStageLabel(widget.stage).toUpperCase(),
                style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(widget.title, style: AlphaType.display(30)),
                  ),
                  Text(
                    '${_selected.length} selected',
                    style: AlphaType.body(12, color: AlphaColors.mute),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_selected.isNotEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final person in _selected.values)
                      InputChip(
                        label: Text('@${_nameOf(person)}'),
                        labelStyle: AlphaType.body(12),
                        backgroundColor: AlphaColors.ink,
                        side: const BorderSide(color: AlphaColors.line),
                        deleteIconColor: AlphaColors.mist,
                        onDeleted: _locked(person)
                            ? null
                            : () => setState(() => _selected.remove(person.id)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                style: AlphaType.body(14),
                decoration: const InputDecoration(
                  hintText: 'Search people',
                  prefixIcon: Icon(Icons.search, color: AlphaColors.mute),
                  isDense: true,
                ),
                onChanged: (value) => setState(() => _search = value),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: Container(
                  constraints: const BoxConstraints(maxHeight: 300),
                  decoration: BoxDecoration(
                    color: AlphaColors.black,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AlphaColors.line),
                  ),
                  child: _loading
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: CircularProgressIndicator(
                              color: AlphaColors.white,
                            ),
                          ),
                        )
                      : matches.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            'No people found.',
                            style: AlphaType.body(13, color: AlphaColors.mute),
                          ),
                        )
                      : ListView(
                          shrinkWrap: true,
                          children: [
                            for (final person in matches)
                              CheckboxListTile(
                                dense: true,
                                value: _selected.containsKey(person.id),
                                activeColor: AlphaColors.white,
                                checkColor: AlphaColors.black,
                                controlAffinity:
                                    ListTileControlAffinity.trailing,
                                secondary: CircleAvatar(
                                  radius: 15,
                                  backgroundColor: AlphaColors.white,
                                  child: Text(
                                    _nameOf(person)[0].toUpperCase(),
                                    style: const TextStyle(
                                      color: AlphaColors.black,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                title: Text(
                                  _nameOf(person),
                                  style: AlphaType.body(14),
                                ),
                                subtitle: _locked(person)
                                    ? Text(
                                        'Handled by · only an admin can remove',
                                        style: AlphaType.body(
                                          11,
                                          color: AlphaColors.mute,
                                        ),
                                      )
                                    : null,
                                onChanged: _locked(person)
                                    ? null
                                    : (checked) => setState(() {
                                        if (checked == true) {
                                          _selected[person.id] = person;
                                        } else {
                                          _selected.remove(person.id);
                                        }
                                      }),
                              ),
                          ],
                        ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      'CANCEL',
                      style: AlphaType.mark(12, color: AlphaColors.mist),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: AlphaColors.white,
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: widget.requireSelection && _selected.isEmpty
                          ? null
                          : () =>
                                Navigator.of(context)
                                    .pop(_selected.values.toList()),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 11,
                        ),
                        child: Text(
                          'SAVE',
                          style: AlphaType.mark(
                            12,
                            color: AlphaColors.black,
                            tracking: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
