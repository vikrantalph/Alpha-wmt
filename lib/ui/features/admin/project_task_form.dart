import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/office_directory.dart';
import '../../../data/firestore/project_directory.dart';
import '../../../data/firestore/project_task_directory.dart';
import '../../../data/notifications/task_notifications.dart';
import '../../core/session_scope.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import 'description_editor.dart';

/// Opens the form for a task that belongs to [project].
Future<bool> openProjectTaskForm(
  BuildContext context,
  ProjectRecord project, {
  ProjectTask? task,
}) async {
  final saved = await showGeneralDialog<bool>(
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
          child: DecoratedBox(
            decoration: const BoxDecoration(
              color: AlphaColors.black,
              border: Border(left: BorderSide(color: AlphaColors.line)),
            ),
            child: ProjectTaskFormPage(project: project, task: task),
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
  return saved == true;
}

class ProjectTaskFormPage extends StatefulWidget {
  const ProjectTaskFormPage({super.key, required this.project, this.task});

  final ProjectRecord project;

  /// Project task being edited. Empty when a new task is being added.
  final ProjectTask? task;

  @override
  State<ProjectTaskFormPage> createState() => _ProjectTaskFormPageState();
}

class _ProjectTaskFormPageState extends State<ProjectTaskFormPage> {
  final _heading = TextEditingController();
  late final QuillController _description;
  late DateTime _start = dateOnly(DateTime.now());
  late DateTime _end = dateOnly(DateTime.now());
  bool _active = true;
  final Set<String> _teams = {};
  final Map<String, OfficePerson> _members = {};
  List<OfficePerson> _people = const [];
  String _memberSearch = '';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    _description = descriptionController(task?.description ?? '');
    if (task != null) {
      _heading.text = task.heading;
      _start = dateOnly(task.startDate);
      _end = dateOnly(task.endDate);
      _active = task.active;
      _teams.addAll(task.teams);
      for (final member in task.members) {
        _members[member.id] = OfficePerson(
          employeeId: member.id,
          name: member.name,
          blocked: false,
          deviceLocked: false,
        );
      }
    }
    _loadPeople();
  }

  Future<void> _loadPeople() async {
    final people = await OfficeDirectory.people();
    if (!mounted || people == null) return;
    setState(() {
      _people = [
        for (final person in people)
          if (!AppConst.isAdmin(person.employeeId)) person,
      ];
    });
  }

  @override
  void dispose() {
    _heading.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool start}) async {
    final initial = start ? _start : _end;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(DateTime.now().year + 5, 12, 31),
      helpText: start ? 'START DATE' : 'END DATE',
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
      if (start) {
        _start = day;
        if (_end.isBefore(day)) _end = day;
      } else {
        _end = day;
      }
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final heading = _heading.text.trim();
    if (heading.isEmpty) {
      setState(() => _error = 'Enter a heading.');
      return;
    }
    if (_end.isBefore(_start)) {
      setState(() => _error = 'The end date cannot be before the start date.');
      return;
    }
    if (_members.isEmpty && _teams.isEmpty) {
      setState(() => _error = 'Add members.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final previous = widget.task;
      final task = ProjectTask(
        id: previous?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
        projectId: previous?.projectId ?? widget.project.id,
        project: previous?.project ?? widget.project.name,
        heading: heading,
        startDate: _start,
        endDate: _end,
        description: descriptionMarkdown(_description),
        active: _active,
        teams: _teams.toList(),
        members: [
          for (final person in _members.values)
            ProjectTeamMember(
              id: person.employeeId,
              name: person.name.trim().isEmpty
                  ? person.employeeId
                  : person.name.trim(),
            ),
        ],
        createdAt: previous?.createdAt ?? DateTime.now(),
      );
      if (previous == null) {
        await ProjectTaskDirectory.add(task);
      } else {
        await ProjectTaskDirectory.update(previous: previous, task: task);
      }
      if (!mounted) return;
      final session = SessionScope.of(context);
      final me = session.account?.employeeId.trim() ?? '';
      final actorName = session.account?.name.trim() ?? '';
      final actor = actorName.isEmpty ? 'Someone' : actorName;
      TaskNotifications.send(
        people: [...task.members, ...?previous?.members],
        title: previous == null ? 'Project task added' : 'Project task updated',
        message: previous == null
            ? '$actor added the project task “${task.heading}” in ${task.project}.'
            : '$actor updated the project task “${task.heading}” in ${task.project}.',
        actorId: me,
      );
      Navigator.of(context).pop(true);
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'The task was not saved. Please try again.';
      });
    }
  }

  String _date(DateTime day) =>
      '${weekdayShort(day)}, ${day.day} ${monthShort(day)} ${day.year}';

  @override
  Widget build(BuildContext context) {
    final query = _memberSearch.trim().toLowerCase();
    final people = [
      for (final person in _people)
        if ((query.isEmpty ||
            person.name.toLowerCase().contains(query) ||
            person.employeeId.toLowerCase().contains(query) ||
            person.department.toLowerCase().contains(query)))
          person,
    ];
    return Scaffold(
      backgroundColor: AlphaColors.black,
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                  child: Row(
                    children: [
                      Material(
                        color: AlphaColors.panel,
                        shape: const CircleBorder(
                          side: BorderSide(color: AlphaColors.line),
                        ),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _saving
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: const SizedBox(
                            width: 44,
                            height: 44,
                            child: Icon(
                              Icons.arrow_back,
                              size: 20,
                              color: AlphaColors.white,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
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
                              widget.task == null
                                  ? 'Add project task'
                                  : 'Edit project task',
                              style: AlphaType.display(34),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                    children: [
                      _Card(
                        number: '01',
                        title: 'Task details',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const _FieldLabel('Heading'),
                            TextField(
                              controller: _heading,
                              enabled: !_saving,
                              textCapitalization: TextCapitalization.sentences,
                              style: AlphaType.body(15),
                              decoration: const InputDecoration(
                                hintText: 'Task heading',
                              ),
                            ),
                            const SizedBox(height: 16),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final start = _DateField(
                                  label: 'Start date',
                                  value: _date(_start),
                                  onTap: _saving
                                      ? null
                                      : () => _pickDate(start: true),
                                );
                                final end = _DateField(
                                  label: 'End date',
                                  value: _date(_end),
                                  onTap: _saving
                                      ? null
                                      : () => _pickDate(start: false),
                                );
                                if (constraints.maxWidth < 480) {
                                  return Column(
                                    children: [
                                      start,
                                      const SizedBox(height: 14),
                                      end,
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    Expanded(child: start),
                                    const SizedBox(width: 12),
                                    Expanded(child: end),
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: 16),
                            const _FieldLabel('Description'),
                            DescriptionEditor(
                              controller: _description,
                              enabled: !_saving,
                            ),
                            const SizedBox(height: 16),
                            const _FieldLabel('Status'),
                            Row(
                              children: [
                                Expanded(
                                  child: _Choice(
                                    label: 'Active',
                                    icon: Icons.check_circle_outline,
                                    selected: _active,
                                    onTap: _saving
                                        ? null
                                        : () => setState(() => _active = true),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _Choice(
                                    label: 'Inactive',
                                    icon: Icons.pause_circle_outline,
                                    selected: !_active,
                                    onTap: _saving
                                        ? null
                                        : () => setState(() => _active = false),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      _Card(
                        number: '02',
                        title: 'Add members',
                        trailing: Text(
                          '${_members.length} selected',
                          style: AlphaType.body(12, color: AlphaColors.mute),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const _FieldLabel('Members'),
                            TextField(
                              enabled: !_saving,
                              style: AlphaType.body(14),
                              decoration: const InputDecoration(
                                hintText: 'Search people',
                                prefixIcon: Icon(
                                  Icons.search,
                                  color: AlphaColors.mute,
                                ),
                                isDense: true,
                              ),
                              onChanged: (value) =>
                                  setState(() => _memberSearch = value),
                            ),
                            const SizedBox(height: 10),
                            if (_members.isNotEmpty) ...[
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final person in _members.values)
                                    _Chip(
                                      label: person.name.trim().isEmpty
                                          ? person.employeeId
                                          : person.name.trim(),
                                      icon: Icons.close,
                                      selected: true,
                                      onTap: _saving
                                          ? null
                                          : () => setState(
                                              () => _members.remove(
                                                person.employeeId,
                                              ),
                                            ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 10),
                            ],
                            Container(
                              constraints: const BoxConstraints(maxHeight: 260),
                              decoration: BoxDecoration(
                                color: AlphaColors.black,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: AlphaColors.line),
                              ),
                              child: people.isEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Text(
                                        'No people found.',
                                        style: AlphaType.body(
                                          13,
                                          color: AlphaColors.mute,
                                        ),
                                      ),
                                    )
                                  : ListView(
                                      shrinkWrap: true,
                                      children: [
                                        for (final person in people)
                                          CheckboxListTile(
                                            value: _members.containsKey(
                                              person.employeeId,
                                            ),
                                            onChanged: _saving
                                                ? null
                                                : (checked) => setState(() {
                                                    if (checked == true) {
                                                      _members[person
                                                              .employeeId] =
                                                          person;
                                                    } else {
                                                      _members.remove(
                                                        person.employeeId,
                                                      );
                                                    }
                                                  }),
                                            activeColor: AlphaColors.white,
                                            checkColor: AlphaColors.black,
                                            controlAffinity:
                                                ListTileControlAffinity
                                                    .trailing,
                                            title: Text(
                                              person.name.trim().isEmpty
                                                  ? person.employeeId
                                                  : person.name.trim(),
                                              style: AlphaType.body(14),
                                            ),
                                          ),
                                      ],
                                    ),
                            ),
                          ],
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: AlphaColors.warning.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AlphaColors.warning.withValues(
                                alpha: 0.45,
                              ),
                            ),
                          ),
                          child: Text(
                            _error!,
                            style: AlphaType.body(13, color: AlphaColors.white),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  decoration: const BoxDecoration(
                    color: AlphaColors.black,
                    border: Border(top: BorderSide(color: AlphaColors.line)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Task for ${widget.project.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AlphaType.body(12, color: AlphaColors.mute),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Material(
                        color: _saving ? AlphaColors.ghost : AlphaColors.white,
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          onTap: _saving ? null : _save,
                          borderRadius: BorderRadius.circular(999),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 14,
                            ),
                            child: _saving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AlphaColors.black,
                                    ),
                                  )
                                : Text(
                                    widget.task == null
                                        ? 'SAVE TASK'
                                        : 'SAVE CHANGES',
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
            ),
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.number,
    required this.title,
    required this.child,
    this.trailing,
  });

  final String number;
  final String title;
  final Widget child;
  final Widget? trailing;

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
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AlphaColors.ink,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AlphaColors.line),
                ),
                child: Text(
                  number,
                  style: AlphaType.figures(11, color: AlphaColors.mist),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: AlphaType.body(17, weight: FontWeight.w700),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text.toUpperCase(),
        style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.4),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FieldLabel(label),
        Material(
          color: AlphaColors.black,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AlphaColors.line),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.calendar_today_outlined,
                    size: 17,
                    color: AlphaColors.mist,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(14),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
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
    return Material(
      color: selected ? AlphaColors.white : AlphaColors.black,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? AlphaColors.white : AlphaColors.line,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? AlphaColors.black : AlphaColors.mist,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: AlphaType.body(
                    14,
                    weight: FontWeight.w700,
                    color: selected ? AlphaColors.black : AlphaColors.white,
                  ),
                ),
              ),
              if (selected)
                const Icon(Icons.check, size: 16, color: AlphaColors.black),
            ],
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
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
    return Material(
      color: selected ? AlphaColors.white : AlphaColors.black,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? AlphaColors.white : AlphaColors.line,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? AlphaColors.black : AlphaColors.mist,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: AlphaType.body(
                  13,
                  weight: FontWeight.w600,
                  color: selected ? AlphaColors.black : AlphaColors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
