import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/firestore/app_const_directory.dart';
import '../../core/alpha_theme.dart';
import '../../core/widgets/sheets.dart';

class AdminProjects extends StatefulWidget {
  const AdminProjects({
    super.key,
    this.showInlineAdd = true,
    this.fromProjectDocument = false,
  });

  /// Shows the name field and ADD button under the list.
  /// The Projects page uses a floating add button instead.
  final bool showInlineAdd;

  /// Lists projects stored in `appconst/project`.
  final bool fromProjectDocument;

  @override
  State<AdminProjects> createState() => _AdminProjectsState();
}

class _AdminProjectsState extends State<AdminProjects> {
  final _name = TextEditingController();
  late List<String> _projects;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _projects = [
      ...(widget.fromProjectDocument
          ? AppConst.pageProjects
          : AppConst.projects),
    ];
    if (widget.fromProjectDocument) _loadPageProjects();
  }

  Future<void> _loadPageProjects() async {
    final projects = await AppConstDirectory.loadPageProjects();
    if (!mounted) return;
    setState(() => _projects = [...projects]);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _store(List<String> next) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await AppConstDirectory.saveProjects(next);
      if (!mounted) return;
      setState(() => _projects = [...AppConst.projects]);
    } on Object {
      if (mounted) setState(() => _error = 'Projects were not saved.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _add() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a project name.');
      return;
    }
    final taken = _projects.any(
      (item) => item.toLowerCase() == name.toLowerCase(),
    );
    if (taken) {
      setState(() => _error = 'That project is already there.');
      return;
    }
    _name.clear();
    await _store([..._projects, name]);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'PROJECTS',
          style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.6),
        ),
        const SizedBox(height: 6),
        Text(
          'Studio work the team is on.',
          style: AlphaType.body(13, color: AlphaColors.mute),
        ),
        const SizedBox(height: 12),
        if (_projects.isEmpty)
          Text(
            'No projects yet.',
            style: AlphaType.body(14, color: AlphaColors.mute),
          )
        else
          for (final name in _projects)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Material(
                color: AlphaColors.panel,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.folder_outlined,
                        size: 18,
                        color: AlphaColors.mist,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          name,
                          style: AlphaType.body(16, weight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        if (widget.showInlineAdd) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  style: AlphaType.body(16),
                  decoration: const InputDecoration(labelText: 'New project'),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: _saving ? AlphaColors.ghost : AlphaColors.white,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  onTap: _saving ? null : _add,
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 16,
                    ),
                    child: Text(
                      'ADD',
                      style: AlphaType.mark(
                        11,
                        color: _saving ? AlphaColors.mute : AlphaColors.black,
                        tracking: 1.2,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: AlphaType.body(13, color: AlphaColors.warning),
            ),
          ],
        ],
      ],
    );
  }
}

/// Asks for a project name and saves it with the studio projects.
Future<bool> showAddProjectSheet(BuildContext context) async {
  final saved = await showStudioSheet<bool>(
    context,
    builder: (context) => const _AddProjectSheet(),
  );
  return saved == true;
}

class _AddProjectSheet extends StatefulWidget {
  const _AddProjectSheet();

  @override
  State<_AddProjectSheet> createState() => _AddProjectSheetState();
}

class _AddProjectSheetState extends State<_AddProjectSheet> {
  final _name = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a project name.');
      return;
    }
    final taken = AppConst.allProjects.any(
      (item) => item.toLowerCase() == name.toLowerCase(),
    );
    if (taken) {
      setState(() => _error = 'That project is already there.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await AppConstDirectory.addPageProject(name);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'The project was not saved.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          const SizedBox(height: 8),
          Text(
            'NEW PROJECT',
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.6),
          ),
          const SizedBox(height: 6),
          Text('Add project', style: AlphaType.display(32)),
          const SizedBox(height: 18),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            style: AlphaType.body(16),
            decoration: const InputDecoration(labelText: 'Project name'),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: AlphaType.body(13, color: AlphaColors.warning),
            ),
          ],
          const SizedBox(height: 20),
          Material(
            color: _saving ? AlphaColors.ghost : AlphaColors.white,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              onTap: _saving ? null : _save,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(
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
                          'ADD PROJECT',
                          style: AlphaType.mark(
                            12,
                            color: AlphaColors.black,
                            tracking: 1.2,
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
}
