import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../data/firestore/project_directory.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';

/// Lists a project's related files and lets the user add more.
class RelatedFilesPanel extends StatefulWidget {
  const RelatedFilesPanel({
    super.key,
    required this.project,
    required this.onChanged,
    this.addedById = '',
    this.addedByName = '',
  });

  final ProjectRecord project;
  final ValueChanged<ProjectRecord> onChanged;
  final String addedById;
  final String addedByName;

  @override
  State<RelatedFilesPanel> createState() => _RelatedFilesPanelState();
}

class _RelatedFilesPanelState extends State<RelatedFilesPanel>
    with ReloadOnRefresh {
  late ProjectRecord _project = widget.project;
  final List<_PendingFile> _pending = [];
  final Map<String, double> _progress = {};
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  Future<void> reloadView() => _refresh();

  /// Picks up files other people added since the project was opened.
  Future<void> _refresh() async {
    try {
      final records = await ProjectDirectory.loadProjects();
      if (!mounted || _saving) return;
      for (final item in records) {
        final same = _project.id.isNotEmpty
            ? item.id == _project.id
            : item.name.toLowerCase() == _project.name.toLowerCase();
        if (!same) continue;
        final before = _project.files.map((file) => file.url).join('|');
        if (before == item.files.map((file) => file.url).join('|')) return;
        setState(() => _project = item);
        widget.onChanged(item);
        return;
      }
    } on Object catch (error) {
      debugPrint('Related files were not refreshed: $error');
    }
  }

  @override
  void dispose() {
    for (final file in _pending) {
      file.label.dispose();
    }
    super.dispose();
  }

  Future<void> _pickFiles() async {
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
            (item) =>
                item.file.name == file.name && item.file.path == file.path,
          )) {
            continue;
          }
          _pending.add(_PendingFile(file));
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
    if (_saving || _pending.isEmpty) return;
    final unnamed = [
      for (final item in _pending)
        if (item.label.text.trim().isEmpty) item.file.name,
    ];
    if (unnamed.isNotEmpty) {
      setState(() => _error = 'Enter a name for ${unnamed.join(', ')}.');
      return;
    }
    final labels = [for (final item in _pending) item.label.text.trim()];
    final onChanged = widget.onChanged;
    final addedById = widget.addedById;
    final addedByName = widget.addedByName;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final projectId = _project.id.isNotEmpty
          ? _project.id
          : DateTime.now().millisecondsSinceEpoch.toString();
      final uploaded = <ProjectFile>[];
      for (final item in _pending) {
        final file = item.file;
        final size = file.lengthSync() ?? await file.length() ?? 0;
        final saved = await ProjectDirectory.uploadFile(
          projectId: projectId,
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
            label: labels[uploaded.length],
            addedById: addedById,
            addedByName: addedByName,
          ),
        );
      }

      final updated = await ProjectDirectory.addFiles(_project, uploaded);
      onChanged(updated);
      if (!mounted) return;
      for (final file in _pending) {
        file.label.dispose();
      }
      setState(() {
        _project = updated;
        _pending.clear();
        _progress.clear();
        _saving = false;
      });
    } on Object catch (error) {
      debugPrint('Related files were not added: $error');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'The files were not added. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final files = _project.files;
    return PopScope(
      canPop: !_saving,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${files.length} ${files.length == 1 ? 'FILE' : 'FILES'}',
            style: AlphaType.mark(11, color: AlphaColors.mute, tracking: 1.4),
          ),
          const SizedBox(height: 12),
          if (files.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'No files attached.',
                style: AlphaType.body(14, color: AlphaColors.mute),
              ),
            )
          else
            for (final file in files)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _SavedFile(file: file),
              ),
          const SizedBox(height: 8),
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: _saving ? null : _pickFiles,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 18,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AlphaColors.line),
                  color: const Color(0xFF111111),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: const BoxDecoration(
                        color: AlphaColors.white,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.add, color: AlphaColors.black),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            files.isEmpty
                                ? 'Add related files'
                                : 'Add more related files',
                            style: AlphaType.body(15, weight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Assets, fonts, and other files. You can select more than one.',
                            style: AlphaType.body(12, color: AlphaColors.mute),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.upload_file_outlined,
                      color: AlphaColors.mist,
                    ),
                  ],
                ),
              ),
            ),
          ),
          for (final item in _pending)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AlphaColors.panel,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AlphaColors.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.insert_drive_file_outlined,
                          size: 18,
                          color: AlphaColors.mist,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.file.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AlphaType.body(13, color: AlphaColors.mist),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove',
                          onPressed: _saving
                              ? null
                              : () => setState(() {
                                  _pending.remove(item);
                                  item.label.dispose();
                                }),
                          icon: const Icon(
                            Icons.close,
                            size: 18,
                            color: AlphaColors.mute,
                          ),
                        ),
                      ],
                    ),
                    TextField(
                      controller: item.label,
                      enabled: !_saving,
                      style: AlphaType.body(14),
                      decoration: const InputDecoration(
                        labelText: 'File name',
                        hintText: 'For example, Assets',
                        isDense: true,
                      ),
                    ),
                    if (_saving) ...[
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                        value: _progress[item.file.name],
                        minHeight: 4,
                        color: AlphaColors.white,
                        backgroundColor: AlphaColors.line,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: AlphaType.body(13, color: AlphaColors.warning),
            ),
          ],
          if (_pending.isNotEmpty) ...[
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: Material(
                color: _saving ? AlphaColors.ghost : AlphaColors.white,
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: _saving ? null : _save,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 12,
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
                            _pending.length == 1
                                ? 'ADD FILE'
                                : 'ADD ${_pending.length} FILES',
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
        ],
      ),
    );
  }
}

class _PendingFile {
  _PendingFile(this.file);

  final PlatformFile file;
  final label = TextEditingController();
}

class _SavedFile extends StatelessWidget {
  const _SavedFile({required this.file});

  final ProjectFile file;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.panel,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () async {
          final uri = Uri.tryParse(file.url);
          if (uri == null || file.url.isEmpty) return;
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        },
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AlphaColors.line),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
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
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.label.isEmpty ? file.name : file.label,
                      style: AlphaType.body(14, weight: FontWeight.w700),
                    ),
                    if (file.label.isNotEmpty)
                      Text(
                        file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(12, color: AlphaColors.mute),
                      ),
                    if (file.addedByName.isNotEmpty)
                      Text(
                        'Added by ${file.addedByName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(11, color: AlphaColors.mute),
                      ),
                  ],
                ),
              ),
              const Icon(
                Icons.download_outlined,
                size: 18,
                color: AlphaColors.mist,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
