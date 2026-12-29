import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/firestore/project_directory.dart';
import '../../core/alpha_theme.dart';
import 'description_editor.dart';
import 'project_access.dart';
import '../../core/session_scope.dart';

/// Opens the project form in a dialog on the right half of the screen.
/// Returns true when it was saved.
Future<bool> openProjectForm(
  BuildContext context, {
  ProjectRecord? project,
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
            child: ProjectFormPage(project: project),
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

class ProjectFormPage extends StatefulWidget {
  const ProjectFormPage({super.key, this.project});

  /// Project being edited. Empty when a new project is being added.
  final ProjectRecord? project;

  @override
  State<ProjectFormPage> createState() => _ProjectFormPageState();
}

class _ProjectFormPageState extends State<ProjectFormPage> {
  late final String _projectId = (widget.project?.id.isNotEmpty ?? false)
      ? widget.project!.id
      : DateTime.now().millisecondsSinceEpoch.toString();
  late final QuillController _description;

  ProjectCompany? _company;
  String? _client;
  String? _project;
  String? _type;
  List<String> _clients = const [];
  List<String> _projects = const [];
  final List<_AttachedFile> _files = [];
  final List<_AttachedFile> _removedFiles = [];
  final Map<String, double> _progress = {};
  final List<ProjectFile> _savedFiles = [];
  final Map<ProjectFile, TextEditingController> _savedLabels = {};

  bool get _editing => widget.project != null;
  bool _saving = false;
  String? _error;

  static const _types = ['Recurring', 'Non recurring'];

  @override
  void initState() {
    super.initState();
    final project = widget.project;
    _description = descriptionController(project?.description ?? '');
    if (project != null) {
      for (final company in projectCompanies) {
        if (company.id == project.companyId ||
            company.name.toLowerCase() == project.company.toLowerCase()) {
          _company = company;
        }
      }
      _client = project.client.trim().isEmpty ? null : project.client.trim();
      _project = project.name.trim().isEmpty ? null : project.name.trim();
      _type = _types.contains(project.type) ? project.type : null;
      for (final file in project.files) {
        _savedFiles.add(file);
        _savedLabels[file] = TextEditingController(text: file.label);
      }
    }
    _loadOptions();
  }

  Future<void> _loadOptions() async {
    try {
      final clients = await ProjectDirectory.loadClients();
      final projects = await ProjectDirectory.loadProjects();
      if (!mounted) return;
      final names = <String>[];
      for (final item in projects) {
        final name = item.name.trim();
        if (name.isEmpty) continue;
        if (names.any((saved) => saved.toLowerCase() == name.toLowerCase())) {
          continue;
        }
        names.add(name);
      }
      setState(() {
        _clients = clients;
        _projects = names;
      });
    } on Object {
      if (mounted) {
        setState(() => _error = 'Clients and projects were not loaded.');
      }
    }
  }

  @override
  void dispose() {
    _description.dispose();
    for (final file in [..._files, ..._removedFiles]) {
      file.dispose();
    }
    for (final controller in _savedLabels.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickFiles() async {
    try {
      final picked = await FilePicker.pickFiles();
      if (!mounted || picked.isEmpty) return;
      final tooLarge = <String>[];
      setState(() {
        for (final file in picked) {
          final size = file.lengthSync() ?? 0;
          if (size > ProjectDirectory.maxFileBytes) {
            tooLarge.add(file.name);
            continue;
          }
          if (_files.any(
            (item) =>
                item.file.name == file.name && item.file.path == file.path,
          )) {
            continue;
          }
          _files.add(_AttachedFile(file));
        }
        if (tooLarge.isNotEmpty) {
          _error = '${tooLarge.join(', ')} is larger than 1 GB.';
        }
      });
    } on Object {
      if (mounted) setState(() => _error = 'Files could not be selected.');
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final company = _company;
    final client = _client?.trim() ?? '';
    final project = _project?.trim() ?? '';
    final type = _type;
    if (company == null) {
      setState(() => _error = 'Choose a company.');
      return;
    }
    if (client.isEmpty) {
      setState(() => _error = 'Choose or add a client.');
      return;
    }
    if (project.isEmpty) {
      setState(() => _error = 'Choose or add a project.');
      return;
    }
    if (type == null) {
      setState(() => _error = 'Choose a project type.');
      return;
    }
    final unnamed = [
      for (final item in _files)
        if (item.label.text.trim().isEmpty) item.file.name,
      for (final file in _savedFiles)
        if ((_savedLabels[file]?.text.trim() ?? '').isEmpty) file.name,
    ];
    if (unnamed.isNotEmpty) {
      setState(() => _error = 'Enter a name for ${unnamed.join(', ')}.');
      return;
    }
    final access = ProjectAccess(SessionScope.of(context));
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final uploaded = <ProjectFile>[
        for (final file in _savedFiles)
          ProjectFile(
            name: file.name,
            url: file.url,
            size: file.size,
            label: _savedLabels[file]?.text.trim() ?? file.label,
            note: file.note,
            addedById: file.addedById,
            addedByName: file.addedByName,
          ),
      ];
      for (final item in _files) {
        final file = item.file;
        final size = file.lengthSync() ?? await file.length() ?? 0;
        final saved = await ProjectDirectory.uploadFile(
          projectId: _projectId,
          name: file.name,
          path: file.path,
          stream: file.readAsByteStream,
          size: size,
          onProgress: (progress) {
            if (!mounted) return;
            setState(() => _progress[file.name] = progress);
          },
        );
        uploaded.add(
          ProjectFile(
            name: saved.name,
            url: saved.url,
            size: saved.size,
            label: item.label.text.trim(),
          ),
        );
      }
      final knownClient = _clients.any(
        (item) => item.toLowerCase() == client.toLowerCase(),
      );
      if (!knownClient) await ProjectDirectory.addClient(client);
      final previousProject = widget.project;
      final record = ProjectRecord(
        id: _projectId,
        name: project,
        companyId: company.id,
        company: company.name,
        client: client,
        type: type,
        description: descriptionMarkdown(_description),
        files: uploaded,
        createdAt: widget.project?.createdAt ?? DateTime.now(),
        createdById: previousProject?.createdById ?? access.employeeId,
        createdByName: previousProject?.createdByName ?? access.employeeName,
        handledById:
            previousProject?.handledById ??
            (access.isClientServicing ? access.employeeId : ''),
        handledByName:
            previousProject?.handledByName ??
            (access.isClientServicing ? access.employeeName : ''),
      );
      final previous = widget.project;
      if (previous != null) {
        await ProjectDirectory.updateProject(
          previous: previous,
          record: record,
        );
      } else {
        await ProjectDirectory.saveProject(record);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      debugPrint('Project was not saved: $error');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'The project was not saved. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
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
                              'PROJECTS',
                              style: AlphaType.mark(
                                11,
                                color: AlphaColors.mist,
                                tracking: 2,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _editing ? 'Edit project' : 'Add project',
                              style: AlphaType.display(36),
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
                      _Section(
                        number: '01',
                        title: 'Project details',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const _Label('Company'),
                            _ChoiceDropdown<ProjectCompany>(
                              value: _company,
                              hint: 'Choose company',
                              icon: Icons.business_outlined,
                              items: projectCompanies,
                              labelOf: (item) => item.name,
                              trailingOf: (item) => item.id,
                              onChanged: _saving
                                  ? null
                                  : (value) => setState(() => _company = value),
                            ),
                            const SizedBox(height: 16),
                            const _Label('Client'),
                            _SearchableDropdown(
                              value: _client,
                              hint: 'Search or add a client',
                              addLabel: 'Add client',
                              icon: Icons.person_outline,
                              options: _clients,
                              enabled: !_saving,
                              onChanged: (value) =>
                                  setState(() => _client = value),
                            ),
                            const SizedBox(height: 16),
                            const _Label('Project'),
                            _SearchableDropdown(
                              value: _project,
                              hint: 'Search or add a project',
                              addLabel: 'Add project',
                              icon: Icons.folder_outlined,
                              options: _projects,
                              enabled: !_saving,
                              onChanged: (value) =>
                                  setState(() => _project = value),
                            ),
                            const SizedBox(height: 16),
                            const _Label('Project type'),
                            Row(
                              children: [
                                for (var i = 0; i < _types.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 10),
                                  Expanded(
                                    child: _TypeChoice(
                                      label: _types[i],
                                      icon: i == 0
                                          ? Icons.autorenew
                                          : Icons.flag_outlined,
                                      selected: _type == _types[i],
                                      onTap: _saving
                                          ? null
                                          : () => setState(
                                              () => _type = _types[i],
                                            ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      _Section(
                        number: '02',
                        title: 'Description',
                        child: DescriptionEditor(
                          controller: _description,
                          enabled: !_saving,
                        ),
                      ),
                      const SizedBox(height: 14),
                      _Section(
                        number: '03',
                        title: 'Related files',
                        trailing: Text(
                          'Optional',
                          style: AlphaType.body(12, color: AlphaColors.mute),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: _saving ? null : _pickFiles,
                                child: CustomPaint(
                                  painter: const _DashedBorder(),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 22,
                                    ),
                                    child: Column(
                                      children: [
                                        Container(
                                          width: 44,
                                          height: 44,
                                          decoration: const BoxDecoration(
                                            color: AlphaColors.ink,
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(
                                            Icons.upload_file_outlined,
                                            color: AlphaColors.white,
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        Text(
                                          'Choose files',
                                          style: AlphaType.body(
                                            15,
                                            weight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          'Assets, fonts, and other files. You can select more than one.',
                                          textAlign: TextAlign.center,
                                          style: AlphaType.body(
                                            12,
                                            color: AlphaColors.mute,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            for (final file in _savedFiles)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: _FileRow(
                                  key: ObjectKey(file),
                                  name: file.name,
                                  size: file.size,
                                  label: _savedLabels[file]!,
                                  enabled: !_saving,
                                  progress: null,
                                  onRemove: _saving
                                      ? null
                                      : () => setState(
                                          () => _savedFiles.remove(file),
                                        ),
                                ),
                              ),
                            for (final file in _files)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: _FileRow(
                                  key: ObjectKey(file),
                                  name: file.file.name,
                                  size: file.file.lengthSync() ?? 0,
                                  label: file.label,
                                  enabled: !_saving,
                                  progress: _saving
                                      ? _progress[file.file.name]
                                      : null,
                                  onRemove: _saving
                                      ? null
                                      : () => setState(() {
                                          _files.remove(file);
                                          _removedFiles.add(file);
                                        }),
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
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline,
                                size: 18,
                                color: AlphaColors.warning,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: AlphaType.body(
                                    13,
                                    color: AlphaColors.white,
                                  ),
                                ),
                              ),
                            ],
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
                          _files.isEmpty
                              ? 'Company, client, project, and type are required.'
                              : '${_files.length} ${_files.length == 1 ? 'file' : 'files'} attached',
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
                                    _editing ? 'SAVE CHANGES' : 'SAVE PROJECT',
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

class _Section extends StatelessWidget {
  const _Section({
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
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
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

class _TypeChoice extends StatelessWidget {
  const _TypeChoice({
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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

class _DashedBorder extends CustomPainter {
  const _DashedBorder();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AlphaColors.ghost
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(16)),
      );
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(metric.extractPath(distance, distance + 6), paint);
        distance += 11;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorder oldDelegate) => false;
}

String _fileSize(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

class _AttachedFile {
  _AttachedFile(this.file);

  final PlatformFile file;
  final label = TextEditingController();

  void dispose() {
    label.dispose();
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    super.key,
    required this.name,
    required this.size,
    required this.label,
    required this.enabled,
    required this.progress,
    required this.onRemove,
  });

  final String name;
  final int size;
  final TextEditingController label;
  final bool enabled;
  final double? progress;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final sizeLabel = _fileSize(size);
    final uploading = progress;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: AlphaColors.black,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AlphaColors.ink,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.insert_drive_file_outlined,
                  size: 18,
                  color: AlphaColors.mist,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(14, weight: FontWeight.w600),
                    ),
                    if (sizeLabel.isNotEmpty || uploading != null)
                      Text(
                        uploading != null
                            ? 'Uploading ${(uploading * 100).round()}%'
                            : sizeLabel,
                        style: AlphaType.body(12, color: AlphaColors.mute),
                      ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onRemove,
                icon: const Icon(
                  Icons.close,
                  size: 18,
                  color: AlphaColors.mute,
                ),
              ),
            ],
          ),
          if (uploading != null)
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 6),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: uploading,
                  minHeight: 3,
                  color: AlphaColors.white,
                  backgroundColor: AlphaColors.line,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 10, 8, 2),
            child: Column(
              children: [
                TextField(
                  controller: label,
                  enabled: enabled,
                  textCapitalization: TextCapitalization.sentences,
                  style: AlphaType.body(14),
                  decoration: const InputDecoration(
                    labelText: 'File name',
                    hintText: 'e.g. Assets',
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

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

class _ChoiceDropdown<T> extends StatelessWidget {
  const _ChoiceDropdown({
    required this.value,
    required this.hint,
    required this.items,
    required this.labelOf,
    required this.onChanged,
    this.trailingOf,
    this.icon,
  });

  final T? value;
  final String hint;
  final List<T> items;
  final String Function(T item) labelOf;
  final String Function(T item)? trailingOf;
  final IconData? icon;
  final ValueChanged<T?>? onChanged;

  @override
  Widget build(BuildContext context) {
    Widget row(T item) {
      final trailing = trailingOf?.call(item);
      return Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18, color: AlphaColors.mist),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(
              labelOf(item),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (trailing != null && trailing.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AlphaColors.ink,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: AlphaColors.line),
              ),
              child: Text(
                trailing,
                style: AlphaType.figures(11, color: AlphaColors.mist),
              ),
            ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
        color: AlphaColors.black,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AlphaColors.line),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          borderRadius: BorderRadius.circular(16),
          dropdownColor: AlphaColors.ink,
          hint: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: AlphaColors.mute),
                const SizedBox(width: 10),
              ],
              Text(hint, style: AlphaType.body(15, color: AlphaColors.mute)),
            ],
          ),
          icon: const Icon(Icons.keyboard_arrow_down, color: AlphaColors.mist),
          style: AlphaType.body(15),
          selectedItemBuilder: (context) => [
            for (final item in items) row(item),
          ],
          items: [
            for (final item in items)
              DropdownMenuItem<T>(value: item, child: row(item)),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _SearchableDropdown extends StatefulWidget {
  const _SearchableDropdown({
    required this.value,
    required this.hint,
    required this.addLabel,
    required this.options,
    required this.enabled,
    required this.onChanged,
    required this.icon,
  });

  final IconData icon;

  final String? value;
  final String hint;
  final String addLabel;
  final List<String> options;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  State<_SearchableDropdown> createState() => _SearchableDropdownState();
}

class _SearchableDropdownState extends State<_SearchableDropdown> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  bool _open = false;

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _choose(String value) {
    widget.onChanged(value);
    _search.clear();
    _focus.unfocus();
    setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim();
    final matches = [
      for (final option in widget.options)
        if (query.isEmpty || option.toLowerCase().contains(query.toLowerCase()))
          option,
    ];
    final exists = widget.options.any(
      (option) => option.toLowerCase() == query.toLowerCase(),
    );
    final selected = widget.value?.trim() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.only(left: 14, right: 4),
          decoration: BoxDecoration(
            color: AlphaColors.black,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _open ? AlphaColors.white : AlphaColors.line,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected.isEmpty || _open ? Icons.search : widget.icon,
                size: 18,
                color: selected.isEmpty ? AlphaColors.mute : AlphaColors.mist,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _search,
                  focusNode: _focus,
                  enabled: widget.enabled,
                  style: AlphaType.body(15),
                  decoration: InputDecoration(
                    filled: false,
                    hintText: selected.isEmpty ? widget.hint : selected,
                    hintStyle: AlphaType.body(
                      15,
                      color: selected.isEmpty
                          ? AlphaColors.mute
                          : AlphaColors.white,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                  ),
                  onTap: () => setState(() => _open = true),
                  onChanged: (_) => setState(() => _open = true),
                ),
              ),
              IconButton(
                onPressed: widget.enabled
                    ? () {
                        setState(() => _open = !_open);
                        if (_open) _focus.requestFocus();
                      }
                    : null,
                icon: Icon(
                  _open ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                  color: AlphaColors.mist,
                ),
              ),
            ],
          ),
        ),
        if (_open)
          Container(
            margin: const EdgeInsets.only(top: 6),
            constraints: const BoxConstraints(maxHeight: 240),
            decoration: BoxDecoration(
              color: AlphaColors.black,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AlphaColors.line),
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 6),
              children: [
                if (query.isNotEmpty && !exists)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 2, 6, 4),
                    child: Material(
                      color: AlphaColors.white,
                      borderRadius: BorderRadius.circular(12),
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        leading: const Icon(
                          Icons.add,
                          color: AlphaColors.black,
                        ),
                        title: Text(
                          '${widget.addLabel} "$query"',
                          style: AlphaType.body(
                            14,
                            weight: FontWeight.w700,
                            color: AlphaColors.black,
                          ),
                        ),
                        onTap: () => _choose(query),
                      ),
                    ),
                  ),
                if (matches.isEmpty && query.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'Type a name to add a new one.',
                      style: AlphaType.body(13, color: AlphaColors.mute),
                    ),
                  ),
                for (final option in matches)
                  ListTile(
                    title: Text(option, style: AlphaType.body(14)),
                    trailing: option.toLowerCase() == selected.toLowerCase()
                        ? const Icon(Icons.check, color: AlphaColors.white)
                        : null,
                    onTap: () => _choose(option),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
