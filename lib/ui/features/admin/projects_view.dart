import 'package:material_ui/material_ui.dart';

import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../../data/firestore/project_directory.dart';
import '../../../app_const.dart';
import '../../core/widgets/ai_markdown.dart';
import 'project_form.dart';
import 'related_files_panel.dart';
import 'project_task_form.dart';
import 'project_task_manager.dart';
import '../../../data/firestore/project_task_directory.dart';
import '../../../data/firestore/task_chat_directory.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import 'project_access.dart';
import '../../../data/firestore/office_directory.dart';

/// Project list and creation for admins and the creative team.
class ProjectsView extends StatefulWidget {
  const ProjectsView({super.key});

  @override
  State<ProjectsView> createState() => _ProjectsViewState();
}

class _ProjectsViewState extends State<ProjectsView> {
  int _revision = 0;

  Future<void> _add() async {
    final saved = await openProjectForm(context);
    if (!mounted || !saved) return;
    setState(() => _revision += 1);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 96),
          children: [
            Text(
              'STUDIO',
              style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
            ),
            const SizedBox(height: 6),
            Text('Projects', style: AlphaType.display(48)),
            const SizedBox(height: 24),
            _ProjectRecords(key: ValueKey(_revision)),
          ],
        ),
        if (ProjectAccess(SessionScope.of(context)).canCreate)
          Positioned(
            right: 20,
            bottom: 16,
            child: Material(
              color: AlphaColors.white,
              shape: const CircleBorder(
                side: BorderSide(color: AlphaColors.white),
              ),
              elevation: 6,
              shadowColor: AlphaColors.black,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _add,
                child: const SizedBox(
                  width: 56,
                  height: 56,
                  child: Icon(Icons.add, size: 26, color: AlphaColors.black),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ProjectRecords extends StatefulWidget {
  const _ProjectRecords({super.key});

  @override
  State<_ProjectRecords> createState() => _ProjectRecordsState();
}

class _ProjectRecordsState extends State<_ProjectRecords> with ReloadOnRefresh {
  List<ProjectRecord> _records = const [];
  bool _loading = true;
  String? _error;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<ProjectRecord> get _visible {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return _records;
    return [
      for (final record in _records)
        if ([
          record.name,
          record.client,
          record.company,
          record.companyId,
          record.type,
          record.description,
          record.handledByName,
        ].any((value) => value.toLowerCase().contains(query)))
          record,
    ];
  }

  Future<void> _delete(ProjectRecord record) async {
    if (!ProjectAccess(SessionScope.of(context)).isAdmin) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: AlphaColors.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: AlphaColors.line),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Delete project?', style: AlphaType.display(28)),
              const SizedBox(height: 10),
              Text(
                '${record.name} and its project tasks will be removed.',
                style: AlphaType.body(14, color: AlphaColors.mist),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(
                      'Cancel',
                      style: AlphaType.body(14, color: AlphaColors.mist),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(
                      'Delete',
                      style: AlphaType.body(
                        14,
                        weight: FontWeight.w700,
                        color: AlphaColors.warning,
                      ),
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
    if (yes != true || !mounted) return;
    try {
      final tasks = await ProjectTaskDirectory.loadFor(record);
      await ProjectDirectory.removeProject(record);
      for (final task in tasks) {
        await const TaskChatDirectory().deleteChat(task);
      }
      if (!mounted) return;
      await _load();
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The project was not deleted.')),
      );
    }
  }

  @override
  Future<void> reloadView() => _load();

  Future<void> _load() async {
    try {
      final records = await ProjectDirectory.loadProjects();
      final tasks = await ProjectTaskDirectory.loadAll();
      if (!mounted) return;
      final access = ProjectAccess(SessionScope.of(context));
      setState(() {
        _records = [
          for (final record in records)
            if (access.canSeeProject(record, tasks)) record,
        ];
        _loading = false;
        _error = null;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Projects were not loaded.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(
          child: CircularProgressIndicator(color: AlphaColors.white),
        ),
      );
    }
    if (_error != null) {
      return Text(
        _error!,
        style: AlphaType.body(14, color: AlphaColors.warning),
      );
    }
    if (_records.isEmpty) {
      return Text(
        ProjectAccess(SessionScope.of(context)).canCreate
            ? 'No projects yet.'
            : 'No projects are shared with you yet.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }
    final visible = _visible;
    final searching = _search.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          style: AlphaType.body(15),
          cursorColor: AlphaColors.white,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search projects by name, client, or company',
            hintStyle: AlphaType.body(14, color: AlphaColors.mute),
            prefixIcon: const Icon(
              Icons.search,
              size: 20,
              color: AlphaColors.mute,
            ),
            suffixIcon: searching
                ? IconButton(
                    tooltip: 'Clear search',
                    onPressed: () => setState(_search.clear),
                    icon: const Icon(
                      Icons.close,
                      size: 18,
                      color: AlphaColors.mute,
                    ),
                  )
                : null,
            filled: true,
            fillColor: const Color(0xFF111111),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 16,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: const BorderSide(color: AlphaColors.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: const BorderSide(color: AlphaColors.line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: const BorderSide(color: AlphaColors.white),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 12),
          child: Text(
            searching
                ? '${visible.length} OF ${_records.length} ${_records.length == 1 ? 'PROJECT' : 'PROJECTS'}'
                : '${_records.length} ${_records.length == 1 ? 'PROJECT' : 'PROJECTS'}',
            style: AlphaType.mark(11, color: AlphaColors.mute, tracking: 1.4),
          ),
        ),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 36),
            child: Column(
              children: [
                const Icon(Icons.search_off, size: 32, color: AlphaColors.mute),
                const SizedBox(height: 12),
                Text(
                  'No projects match “${_search.text.trim()}”.',
                  textAlign: TextAlign.center,
                  style: AlphaType.body(14, color: AlphaColors.mute),
                ),
              ],
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 900 ? 2 : 1;
              const gap = 14.0;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final record in visible)
                    SizedBox(
                      width: width,
                      child: _ProjectCard(
                        record: record,
                        onDelete: ProjectAccess(SessionScope.of(context)).isAdmin
                            ? () => _delete(record)
                            : null,
                        onTap: () async {
                          await Navigator.of(context).push<bool>(
                            MaterialPageRoute<bool>(
                              builder: (context) =>
                                  _ProjectDetail(record: record),
                            ),
                          );
                          if (mounted) await _load();
                        },
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.record,
    required this.onTap,
    this.onDelete,
  });

  final ProjectRecord record;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  Future<void> _menu(BuildContext context, Offset position) async {
    final onDelete = this.onDelete;
    if (onDelete == null) return;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx,
        position.dy,
      ),
      color: AlphaColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AlphaColors.line),
      ),
      items: [
        PopupMenuItem(
          value: 'delete',
          child: Text(
            'Delete',
            style: AlphaType.body(
              14,
              weight: FontWeight.w700,
              color: AlphaColors.warning,
            ),
          ),
        ),
      ],
    );
    if (choice == 'delete') onDelete();
  }

  @override
  Widget build(BuildContext context) {
    final description = record.description
        .replaceAll(RegExp(r'[*_`>#]'), '')
        .replaceAll(RegExp(r'\[([^\]]+)\]\([^)]+\)'), r'$1')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        onSecondaryTapDown: onDelete == null
            ? null
            : (details) => _menu(context, details.globalPosition),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AlphaColors.line),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF171717), Color(0xFF090909)],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: AlphaColors.white,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: const Icon(
                        Icons.folder_outlined,
                        color: AlphaColors.black,
                      ),
                    ),
                    const Spacer(),
                    if (record.type.isNotEmpty)
                      _ListPill(
                        icon: record.type == 'Recurring'
                            ? Icons.autorenew
                            : Icons.flag_outlined,
                        label: record.type,
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                AlphaDisplayText(
                  record.name,
                  size: 30,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AlphaType.body(
                      13,
                      color: AlphaColors.mute,
                      height: 1.4,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const Divider(height: 1, color: AlphaColors.line),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (record.company.isNotEmpty)
                            _ListPill(
                              icon: Icons.business_outlined,
                              label: record.companyId.isEmpty
                                  ? record.company
                                  : '${record.company} · ${record.companyId}',
                            ),
                          if (record.client.isNotEmpty)
                            _ListPill(
                              icon: Icons.person_outline,
                              label: record.client,
                            ),
                          if (record.handledByName.isNotEmpty)
                            _ListPill(
                              icon: Icons.assignment_ind_outlined,
                              label: 'Handled by ${record.handledByName}',
                            ),
                          if (record.files.isNotEmpty)
                            _ListPill(
                              icon: Icons.attach_file,
                              label: record.files.length == 1
                                  ? '1 file'
                                  : '${record.files.length} files',
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: AlphaColors.ink,
                        shape: BoxShape.circle,
                        border: Border.all(color: AlphaColors.line),
                      ),
                      child: const Icon(
                        Icons.arrow_forward,
                        size: 16,
                        color: AlphaColors.white,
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
}

class _ListPill extends StatelessWidget {
  const _ListPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AlphaColors.ink,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AlphaColors.mist),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AlphaType.body(12, color: AlphaColors.mist),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProjectDetail extends StatefulWidget {
  const _ProjectDetail({required this.record});

  final ProjectRecord record;

  @override
  State<_ProjectDetail> createState() => _ProjectDetailState();
}

class _ProjectDetailState extends State<_ProjectDetail> with ReloadOnRefresh {
  late ProjectRecord _record = widget.record;
  List<ProjectTask> _projectTasks = const [];
  bool _loadingTasks = true;
  bool _changed = false;
  String? _taskError;

  @override
  void initState() {
    super.initState();
    _loadTasks();
  }

  @override
  Future<void> reloadView() async {
    try {
      final records = await ProjectDirectory.loadProjects();
      if (!mounted) return;
      for (final record in records) {
        final same = _record.id.isNotEmpty
            ? record.id == _record.id
            : record.name.toLowerCase() == _record.name.toLowerCase();
        if (!same) continue;
        setState(() => _record = record);
        break;
      }
    } on Object {
      // The task list below still reloads.
    }
    await _loadTasks();
  }

  Future<void> _loadTasks() async {
    try {
      final projectTasks = await ProjectTaskDirectory.loadFor(_record);
      if (!mounted) return;
      final access = ProjectAccess(SessionScope.of(context));
      setState(() {
        _loadingTasks = false;
        _projectTasks = access.visibleTasks(_record, projectTasks);
        _taskError = null;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _loadingTasks = false;
        _taskError = 'Project tasks were not loaded.';
      });
    }
  }

  Future<void> _reloadProject() async {
    final records = await ProjectDirectory.loadProjects();
    if (!mounted) return;
    final updated = ProjectDirectory.lastUpdated;
    if (_record.id.isEmpty && updated != null) {
      setState(() => _record = updated);
      return;
    }
    for (final item in records) {
      final same = _record.id.isNotEmpty
          ? item.id == _record.id
          : item.name.toLowerCase() == _record.name.toLowerCase();
      if (same) {
        setState(() => _record = item);
        break;
      }
    }
  }

  Future<void> _edit() async {
    final saved = await openProjectForm(context, project: _record);
    if (!mounted || !saved) return;
    _changed = true;
    await _reloadProject();
    await _loadTasks();
  }

  Future<void> _showDescription(ProjectRecord record) {
    return _showDetailDialog(
      context,
      title: 'Description',
      icon: Icons.notes,
      child: record.description.trim().isEmpty
          ? Text(
              'No description yet.',
              style: AlphaType.body(14, color: AlphaColors.mute),
            )
          : AiMarkdown(text: record.description),
    );
  }

  Future<void> _showFiles(ProjectRecord record) {
    final access = ProjectAccess(SessionScope.of(context));
    return _showDetailDialog(
      context,
      title: 'Related files',
      icon: Icons.attach_file,
      child: RelatedFilesPanel(
        project: record,
        addedById: access.employeeId,
        addedByName: access.employeeName,
        onChanged: (updated) {
          if (!mounted) return;
          setState(() {
            _record = updated;
            _changed = true;
          });
        },
      ),
    );
  }

  Future<void> _changeHandler() async {
    if (!ProjectAccess(SessionScope.of(context)).isAdmin) return;
    final people = await OfficeDirectory.people();
    if (!mounted) return;
    if (people == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('People were not loaded.')));
      return;
    }
    final servicing = [
      for (final person in people)
        if (!person.blocked && AppConst.isClientServicing(person.department))
          person,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    final chosen = await showDialog<OfficePerson>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: AlphaColors.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: AlphaColors.line),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 560),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Handled by', style: AlphaType.display(30)),
                const SizedBox(height: 6),
                Text(
                  'Choose the client servicing person who handles this project.',
                  style: AlphaType.body(13, color: AlphaColors.mute),
                ),
                const SizedBox(height: 14),
                if (servicing.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      'No client servicing members were found.',
                      style: AlphaType.body(14, color: AlphaColors.mute),
                    ),
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final person in servicing)
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            leading: CircleAvatar(
                              backgroundColor: AlphaColors.white,
                              child: Text(
                                person.name.trim().isEmpty
                                    ? '?'
                                    : person.name.trim()[0].toUpperCase(),
                                style: const TextStyle(
                                  color: AlphaColors.black,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            title: Text(
                              person.name.trim().isEmpty
                                  ? person.employeeId
                                  : person.name.trim(),
                              style: AlphaType.body(15),
                            ),
                            subtitle: Text(
                              person.department,
                              style: AlphaType.body(
                                12,
                                color: AlphaColors.mute,
                              ),
                            ),
                            trailing:
                                person.employeeId.trim().toUpperCase() ==
                                    _record.handledById.trim().toUpperCase()
                                ? const Icon(
                                    Icons.check,
                                    color: AlphaColors.white,
                                  )
                                : null,
                            onTap: () => Navigator.of(context).pop(person),
                          ),
                      ],
                    ),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      'CANCEL',
                      style: AlphaType.mark(12, color: AlphaColors.mist),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    final current = _record;
    final name = chosen.name.trim().isEmpty
        ? chosen.employeeId
        : chosen.name.trim();
    final updated = ProjectRecord(
      id: current.id,
      name: current.name,
      companyId: current.companyId,
      company: current.company,
      client: current.client,
      type: current.type,
      description: current.description,
      files: current.files,
      createdAt: current.createdAt,
      createdById: current.createdById,
      createdByName: current.createdByName,
      handledById: chosen.employeeId.trim(),
      handledByName: name,
    );
    try {
      await ProjectDirectory.updateProject(previous: current, record: updated);
      if (!mounted) return;
      setState(() {
        _record = updated;
        _changed = true;
      });
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The handler was not changed.')),
      );
    }
  }

  Future<void> _openTask(ProjectTask task) async {
    final changed = await openProjectTaskManager(
      context,
      project: _record,
      task: task,
      canManage: ProjectAccess(SessionScope.of(context)).canEdit(_record),
    );
    if (!mounted || !changed) return;
    await _loadTasks();
  }

  Future<void> _addTask() async {
    final saved = await openProjectTaskForm(context, _record);
    if (!mounted || !saved) return;
    await _loadTasks();
  }

  Future<void> _deleteTask(ProjectTask task) async {
    if (!ProjectAccess(SessionScope.of(context)).canDeleteTask(_record)) {
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: AlphaColors.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: AlphaColors.line),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Delete project task?', style: AlphaType.display(28)),
              const SizedBox(height: 10),
              Text(
                '${task.heading} and its board tasks will be removed.',
                style: AlphaType.body(14, color: AlphaColors.mist),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(
                      'Cancel',
                      style: AlphaType.body(14, color: AlphaColors.mist),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(
                      'Delete',
                      style: AlphaType.body(
                        14,
                        weight: FontWeight.w700,
                        color: AlphaColors.warning,
                      ),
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
    if (yes != true || !mounted) return;
    try {
      await ProjectTaskDirectory.remove(task);
      await const TaskChatDirectory().deleteChat(task);
      if (!mounted) return;
      setState(() {
        _projectTasks = [
          for (final item in _projectTasks)
            if (!(task.id.isNotEmpty && item.id == task.id) &&
                !(task.id.isEmpty &&
                    item.id.isEmpty &&
                    item.heading == task.heading &&
                    item.createdAt == task.createdAt))
              item,
        ];
        _changed = true;
      });
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The project task was not deleted.')),
      );
    }
  }

  Widget _taskSections() {
    if (_loadingTasks) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: CircularProgressIndicator(color: AlphaColors.white),
        ),
      );
    }
    if (_taskError != null && _projectTasks.isEmpty) {
      return Text(
        _taskError!,
        style: AlphaType.body(14, color: AlphaColors.warning),
      );
    }
    if (_projectTasks.isEmpty) {
      return Text(
        'No tasks for this project yet. Use + to add one.',
        style: AlphaType.body(14, color: AlphaColors.mute),
      );
    }

    final groups = <Widget>[];

    void heading(String label, int count, {bool separated = false}) {
      if (separated) {
        groups.add(
          const Padding(
            padding: EdgeInsets.only(top: 8, bottom: 14),
            child: Divider(height: 1, color: AlphaColors.line),
          ),
        );
      }
      groups.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Text(
                label.toUpperCase(),
                style: AlphaType.mark(
                  11,
                  color: AlphaColors.mist,
                  tracking: 1.4,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$count',
                style: AlphaType.figures(12, color: AlphaColors.mute),
              ),
            ],
          ),
        ),
      );
    }

    final active = [
      for (final task in _projectTasks)
        if (task.active) task,
    ];
    final inactive = [
      for (final task in _projectTasks)
        if (!task.active) task,
    ];
    Widget grid(List<ProjectTask> tasks) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 1200
              ? 3
              : constraints.maxWidth >= 680
              ? 2
              : 1;
          const gap = 12.0;
          final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final task in tasks)
                SizedBox(
                  width: width,
                  child: _ProjectTaskTile(
                    task: task,
                    onTap: () => _openTask(task),
                    onDelete:
                        ProjectAccess(
                          SessionScope.of(context),
                        ).canDeleteTask(_record)
                        ? () => _deleteTask(task)
                        : null,
                  ),
                ),
            ],
          );
        },
      );
    }

    if (active.isNotEmpty) {
      heading('Active project tasks', active.length);
      groups.add(grid(active));
    }
    if (inactive.isNotEmpty) {
      heading(
        'Inactive project tasks',
        inactive.length,
        separated: groups.isNotEmpty,
      );
      groups.add(grid(inactive));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: groups,
    );
  }

  @override
  Widget build(BuildContext context) {
    final record = _record;
    final activeTasks = _projectTasks.where((task) => task.active).length;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        backgroundColor: AlphaColors.black,
        body: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  Container(
                    color: AlphaColors.black,
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                    child: Row(
                      children: [
                        _CircleButton(
                          icon: Icons.arrow_back,
                          tooltip: 'Back',
                          onTap: () => Navigator.of(context).pop(_changed),
                        ),
                        const Spacer(),
                        if (ProjectAccess(SessionScope.of(context))
                            .canEdit(record))
                          _CircleButton(
                            icon: Icons.edit_outlined,
                            tooltip: 'Edit project',
                            onTap: _edit,
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 110),
                      children: [
                        Container(
                          padding: const EdgeInsets.all(22),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(26),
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
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      color: AlphaColors.white,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: const Icon(
                                      Icons.folder_outlined,
                                      color: AlphaColors.black,
                                    ),
                                  ),
                                  const Spacer(),
                                  if (record.type.isNotEmpty)
                                    _Pill(
                                      icon: record.type == 'Recurring'
                                          ? Icons.autorenew
                                          : Icons.flag_outlined,
                                      label: record.type,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 20),
                              Text(
                                'PROJECT',
                                style: AlphaType.mark(
                                  11,
                                  color: AlphaColors.mist,
                                  tracking: 2,
                                ),
                              ),
                              const SizedBox(height: 4),
                              AlphaDisplayText(
                                record.name,
                                size: 40,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 18),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (record.company.isNotEmpty)
                                    _Pill(
                                      icon: Icons.business_outlined,
                                      label: record.companyId.isEmpty
                                          ? record.company
                                          : '${record.company} · ${record.companyId}',
                                    ),
                                  if (record.client.isNotEmpty)
                                    _Pill(
                                      icon: Icons.person_outline,
                                      label: record.client,
                                    ),
                                  if (record.handledByName.isNotEmpty ||
                                      ProjectAccess(SessionScope.of(context))
                                          .isAdmin)
                                    _Pill(
                                      icon: Icons.assignment_ind_outlined,
                                      label: record.handledByName.isEmpty
                                          ? 'Handled by: not set'
                                          : 'Handled by ${record.handledByName}',
                                    ),
                                  if (ProjectAccess(SessionScope.of(context))
                                      .isAdmin)
                                    _DetailButton(
                                      icon: Icons.swap_horiz,
                                      label: 'Change handler',
                                      onTap: _changeHandler,
                                    ),
                                  _DetailButton(
                                    icon: Icons.notes,
                                    label: 'Description',
                                    onTap: () => _showDescription(record),
                                  ),
                                  _DetailButton(
                                    icon: Icons.attach_file,
                                    label: record.files.isEmpty
                                        ? 'Related files'
                                        : 'Related files · ${record.files.length}',
                                    onTap: () => _showFiles(record),
                                  ),
                                ],
                              ),
                              if (!_loadingTasks &&
                                  _projectTasks.isNotEmpty) ...[
                                const SizedBox(height: 22),
                                Row(
                                  children: [
                                    Text(
                                      '$activeTasks of ${_projectTasks.length} project tasks active',
                                      style: AlphaType.body(
                                        13,
                                        color: AlphaColors.mist,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      '${(activeTasks / _projectTasks.length * 100).round()}%',
                                      style: AlphaType.figures(13),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: LinearProgressIndicator(
                                    value: activeTasks / _projectTasks.length,
                                    minHeight: 6,
                                    color: AlphaColors.white,
                                    backgroundColor: AlphaColors.line,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        _Panel(
                          title: 'Project tasks',
                          icon: Icons.checklist,
                          trailing: _loadingTasks
                              ? null
                              : '${_projectTasks.length}',
                          child: _taskSections(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (ProjectAccess(SessionScope.of(context)).canEdit(record))
                Positioned(
                  right: 20,
                  bottom: 16,
                  child: Material(
                    color: AlphaColors.white,
                    shape: const CircleBorder(
                      side: BorderSide(color: AlphaColors.white),
                    ),
                    elevation: 6,
                    shadowColor: AlphaColors.black,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _addTask,
                      child: const Tooltip(
                        message: 'Add task',
                        child: SizedBox(
                          width: 56,
                          height: 56,
                          child: Icon(
                            Icons.add,
                            size: 26,
                            color: AlphaColors.black,
                          ),
                        ),
                      ),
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

Future<void> _showDetailDialog(
  BuildContext context, {
  required String title,
  required IconData icon,
  required Widget child,
  String? trailing,
}) {
  return showGeneralDialog<void>(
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
          width: size.width / 2,
          height: size.height,
          child: Material(
            color: AlphaColors.black,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                border: Border(left: BorderSide(color: AlphaColors.line)),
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
                          if (trailing != null)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: Text(
                                trailing,
                                style: AlphaType.figures(
                                  13,
                                  color: AlphaColors.mute,
                                ),
                              ),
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

class _DetailButton extends StatelessWidget {
  const _DetailButton({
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

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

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
            child: Icon(icon, size: 20, color: AlphaColors.white),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: AlphaColors.ink,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: AlphaColors.mist),
          const SizedBox(width: 6),
          Text(label, style: AlphaType.body(13, color: AlphaColors.mist)),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.icon,
    required this.child,
    this.trailing,
  });

  final String title;
  final IconData icon;
  final Widget child;
  final String? trailing;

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
              Expanded(
                child: Text(
                  title,
                  style: AlphaType.body(17, weight: FontWeight.w700),
                ),
              ),
              if (trailing != null)
                Text(
                  trailing!,
                  style: AlphaType.figures(13, color: AlphaColors.mute),
                ),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _TaskChip extends StatelessWidget {
  const _TaskChip({required this.label, this.initials = false});

  final String label;
  final bool initials;

  String get _initials {
    final parts = label
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(initials ? 4 : 9, 4, 10, 4),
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
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: AlphaColors.white,
                shape: BoxShape.circle,
              ),
              child: Text(
                _initials,
                style: AlphaType.body(
                  9,
                  weight: FontWeight.w700,
                  color: AlphaColors.black,
                ),
              ),
            ),
          const SizedBox(width: 6),
          Text(label, style: AlphaType.body(12, color: AlphaColors.mist)),
        ],
      ),
    );
  }
}

class _ProjectTaskTile extends StatelessWidget {
  const _ProjectTaskTile({
    required this.task,
    required this.onTap,
    this.onDelete,
  });

  final ProjectTask task;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  Future<void> _menu(BuildContext context, Offset position) async {
    final onDelete = this.onDelete;
    if (onDelete == null) return;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx,
        position.dy,
      ),
      color: AlphaColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AlphaColors.line),
      ),
      items: [
        PopupMenuItem(
          value: 'delete',
          child: Text(
            'Delete',
            style: AlphaType.body(
              14,
              weight: FontWeight.w700,
              color: AlphaColors.warning,
            ),
          ),
        ),
      ],
    );
    if (choice == 'delete') onDelete();
  }

  @override
  Widget build(BuildContext context) {
    String day(DateTime value) =>
        '${value.day} ${monthShort(value)} ${value.year}';
    final members = [
      for (final member in task.members)
        if (member.name.trim().isNotEmpty) member.name.trim(),
    ];
    final days = task.endDate.difference(task.startDate).inDays + 1;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        onSecondaryTapDown: onDelete == null
            ? null
            : (details) => _menu(context, details.globalPosition),
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AlphaColors.line),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: task.active
                  ? const [Color(0xFF191919), Color(0xFF0B0B0B)]
                  : const [Color(0xFF121212), Color(0xFF090909)],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: task.active ? AlphaColors.white : AlphaColors.ink,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      Icons.task_alt,
                      size: 20,
                      color: task.active ? AlphaColors.black : AlphaColors.mute,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: task.active
                          ? AlphaColors.white.withValues(alpha: 0.1)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: task.active
                            ? AlphaColors.white.withValues(alpha: 0.35)
                            : AlphaColors.line,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: task.active
                                ? AlphaColors.white
                                : AlphaColors.mute,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          task.statusLabel,
                          style: AlphaType.body(
                            11,
                            weight: FontWeight.w700,
                            color: task.active
                                ? AlphaColors.white
                                : AlphaColors.mute,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              AlphaDisplayText(
                task.heading,
                size: 26,
                color: task.active ? AlphaColors.white : AlphaColors.mute,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (task.description.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  task.description
                      .replaceAll(RegExp(r'\[([^\]]+)\]\([^)]+\)'), r'$1')
                      .replaceAll(RegExp(r'[*_`>#]'), '')
                      .replaceAll(RegExp(r'\s+'), ' ')
                      .trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AlphaType.body(
                    13,
                    color: AlphaColors.mist,
                    height: 1.45,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AlphaColors.black.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AlphaColors.line),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.calendar_today_outlined,
                      size: 15,
                      color: AlphaColors.mute,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${day(task.startDate)}  –  ${day(task.endDate)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(12, color: AlphaColors.mist),
                      ),
                    ),
                    if (days > 0)
                      Text(
                        days == 1 ? '1 day' : '$days days',
                        style: AlphaType.body(12, color: AlphaColors.mute),
                      ),
                  ],
                ),
              ),
              if (members.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Divider(height: 1, color: AlphaColors.line),
                const SizedBox(height: 14),
              ],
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
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final name in members)
                      _TaskChip(label: name, initials: true),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
