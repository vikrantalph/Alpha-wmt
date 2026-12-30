import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../data/chat/chat_link_preview.dart';
import '../../../data/firestore/activity_log.dart';
import '../../../data/firestore/office_directory.dart';
import '../../../data/firestore/project_directory.dart';
import '../../../data/firestore/project_task_directory.dart';
import '../../../data/firestore/task_chat_directory.dart';
import '../../../data/firestore/task_manager_directory.dart';
import '../../../data/notifications/task_chat_link.dart';
import '../../../data/notifications/task_notifications.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/widgets/enter_to_send.dart';
import '../chat/chat_message.dart';
import 'note_media_viewer.dart';

const _mentionColor = Color(0xFF8AB4FF);

/// Opens the chat of one task manager in a side panel.
Future<void> openTaskChat(
  BuildContext context, {
  required ProjectRecord project,
  required ProjectTask task,
  required ProjectTeamMember author,
  bool readOnly = false,
}) async {
  final link = taskChatLinkFor(task);
  TaskChatLink.showing = link;
  try {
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
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.viewInsetsOf(context).bottom,
                    ),
                    child: TaskChatPanel(
                      project: project,
                      task: task,
                      author: author,
                      readOnly: readOnly,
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
  } finally {
    if (TaskChatLink.showing == link) TaskChatLink.showing = null;
  }
}

/// What the board adds to the chat: older notes and people on columns.
typedef TaskChatBoard = ({
  List<TaskManagerItem> items,
  List<TaskManagerColumnTags> columns,
  List<ProjectTeamMember> teamPeople,
});

Future<TaskChatBoard> _loadBoard(ProjectTask task) async {
  final items = await TaskManagerDirectory.loadFor(task);
  final columns = await TaskManagerDirectory.loadColumnTagEntries(task);
  final teamPeople = <ProjectTeamMember>[];
  if (task.members.isEmpty && task.teams.isNotEmpty) {
    for (final person
        in await OfficeDirectory.people() ?? const <OfficePerson>[]) {
      if (!person.blocked &&
          task.tags(employeeId: '', department: person.department)) {
        teamPeople.add(
          ProjectTeamMember(id: person.employeeId, name: person.name.trim()),
        );
      }
    }
  }
  return (items: items, columns: columns, teamPeople: teamPeople);
}

void _notifyMentioned(ProjectTask task, TaskChatMessage message) {
  final note = message.note;
  final link = taskChatLinkFor(task);
  final text = taskChatNotice(task, note);
  TaskNotifications.send(
    people: message.mentions,
    title: taskChatTitle,
    message: text,
    actorId: note.authorId,
    link: link,
  );
  unawaited(
    ActivityLog.recordAll([
      for (final person in message.mentions)
        ActivityEntry(
          kind: ActivityKind.mention,
          text: text,
          actorId: note.authorId,
          actorName: note.authorName,
          targetId: person.id,
          targetName: mentionName(person),
          ref: link,
        ),
    ]),
  );
}

TextSpan _withMentions(
  String text,
  List<ProjectTeamMember> people,
  TextStyle? style,
) {
  final spans = <TextSpan>[];
  var at = 0;
  for (final mention in findMentions(text, people)) {
    if (mention.start > at) {
      spans.add(TextSpan(text: text.substring(at, mention.start)));
    }
    spans.add(
      TextSpan(
        text: text.substring(mention.start, mention.end),
        style: TextStyle(
          color: _mentionColor,
          fontWeight: FontWeight.w700,
          backgroundColor: _mentionColor.withValues(alpha: 0.14),
        ),
      ),
    );
    at = mention.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return TextSpan(style: style, children: spans);
}

class _MentionController extends TextEditingController {
  List<ProjectTeamMember> people = const [];

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return _withMentions(text, people, style);
  }
}

/// The shared chat of one task manager, where added people can be mentioned.
class TaskChatPanel extends StatefulWidget {
  const TaskChatPanel({
    super.key,
    required this.project,
    required this.task,
    required this.author,
    this.readOnly = false,
    this.store = const TaskChatDirectory(),
    this.loadBoard = _loadBoard,
    this.notify = _notifyMentioned,
  });

  final ProjectRecord project;
  final ProjectTask task;
  final ProjectTeamMember author;
  final bool readOnly;
  final TaskChatStore store;
  final Future<TaskChatBoard> Function(ProjectTask task) loadBoard;
  final void Function(ProjectTask task, TaskChatMessage message) notify;

  @override
  State<TaskChatPanel> createState() => _TaskChatPanelState();
}

final _tagAtCursor = RegExp(r'(?:^|\s)@([^@\n]{0,40})$');

class _TaskChatPanelState extends State<TaskChatPanel> {
  final _note = _MentionController();
  final _focus = FocusNode();
  final List<PlatformFile> _pending = [];
  final Map<String, double> _progress = {};
  StreamSubscription<List<TaskChatMessage>>? _watch;
  List<TaskManagerItem> _items = const [];
  List<TaskChatMessage> _sent = const [];
  List<TaskChatMessage> _messages = const [];
  bool _loading = true;
  bool _failed = false;
  bool _saving = false;
  String? _error;

  int? _tagStart;
  int? _dismissed;
  List<ProjectTeamMember> _matches = const [];
  int _highlight = 0;

  @override
  void initState() {
    super.initState();
    _setPeople(const (items: [], columns: [], teamPeople: []));
    _note.addListener(_onText);
    _watch = widget.store
        .watch(widget.task)
        .listen(
          (messages) {
            if (!mounted) return;
            setState(() {
              _sent = messages;
              _messages = mergeTaskChat(_items, _sent);
              _loading = false;
              _failed = false;
            });
          },
          onError: (Object error) {
            debugPrint('Task chat was not loaded: $error');
            if (!mounted) return;
            setState(() {
              _loading = false;
              _failed = true;
            });
          },
        );
    _loadPeople();
  }

  Future<void> _loadPeople() async {
    try {
      final board = await widget.loadBoard(widget.task);
      if (!mounted) return;
      setState(() {
        _items = board.items;
        _messages = mergeTaskChat(_items, _sent);
        _setPeople(board);
      });
      _onText();
    } on Object catch (error) {
      debugPrint('Task chat people were not loaded: $error');
    }
  }

  void _setPeople(TaskChatBoard board) {
    _note.people = taskChatPeople(
      project: widget.project,
      task: widget.task,
      columns: board.columns,
      items: board.items,
      teamPeople: board.teamPeople,
      except: widget.author.id,
    );
  }

  @override
  void dispose() {
    _watch?.cancel();
    _note.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onText() {
    final value = _note.value;
    final cursor = value.selection.isValid && value.selection.isCollapsed
        ? value.selection.baseOffset
        : -1;
    if (cursor < 0 || cursor > value.text.length) return _closeTags();
    final match = _tagAtCursor.firstMatch(value.text.substring(0, cursor));
    if (match == null) {
      _dismissed = null;
      return _closeTags();
    }
    final query = match.group(1)!.toLowerCase();
    final start = cursor - query.length - 1;
    if (start == _dismissed) return _closeTags();
    _dismissed = null;
    final matches = [
      for (final person in _note.people)
        if (_fits(mentionName(person).toLowerCase(), query)) person,
    ];
    if (matches.isEmpty) return _closeTags();
    setState(() {
      if (start != _tagStart || _highlight >= matches.length) _highlight = 0;
      _tagStart = start;
      _matches = matches;
    });
  }

  bool _fits(String name, String query) {
    if (query.isEmpty) return true;
    if (query.startsWith(' ')) return false;
    return name.startsWith(query) || name.contains(' $query');
  }

  void _closeTags() {
    if (_tagStart == null) return;
    setState(() {
      _tagStart = null;
      _matches = const [];
      _highlight = 0;
    });
  }

  void _move(int by) {
    setState(() => _highlight = (_highlight + by) % _matches.length);
  }

  void _insert(int start, int end, String inserted) {
    final text = _note.text.replaceRange(start, end, inserted);
    _note.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + inserted.length),
    );
    _focus.requestFocus();
  }

  void _pick(ProjectTeamMember person) {
    final start = _tagStart;
    if (start == null) return;
    _insert(start, _note.selection.baseOffset, '@${mentionName(person)} ');
  }

  void _startMention() {
    final text = _note.text;
    final selection = _note.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final gap = start > 0 && text[start - 1].trim().isNotEmpty ? ' ' : '';
    _dismissed = null;
    _insert(start, end, '$gap@');
  }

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

  Future<void> _send() async {
    if (_saving) return;
    final text = _note.text.trim();
    if (text.isEmpty && _pending.isEmpty) return;
    final task = widget.task;
    final author = widget.author;
    final store = widget.store;
    final notify = widget.notify;
    final mentions = mentionedPeople(text, _note.people);
    setState(() {
      _saving = true;
      _error = null;
      _progress.clear();
    });
    final noteId = DateTime.now().microsecondsSinceEpoch.toString();
    try {
      final files = <TaskManagerNoteFile>[];
      final folder = task.id.isEmpty ? noteId : task.id;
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
      final message = TaskChatMessage(
        note: TaskManagerNote(
          id: noteId,
          text: text,
          authorId: author.id,
          authorName: author.name,
          createdAt: DateTime.now(),
          files: files,
        ),
        mentions: mentions,
      );
      await store.send(task, message);
      if (mentions.isNotEmpty) notify(task, message);
      if (!mounted) return;
      _note.clear();
      setState(() {
        _pending.clear();
        _progress.clear();
        _saving = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'The message was not sent. Please try again.';
      });
    }
  }

  Widget _entry(TaskChatMessage message, TaskChatMessage? previous) {
    final at = message.note.createdAt?.toLocal();
    final before = previous?.note.createdAt?.toLocal();
    final newDay = at != null && (before == null || !isSameDay(before, at));
    final grouped =
        !newDay &&
        previous != null &&
        previous.note.authorId.trim().toUpperCase() ==
            message.note.authorId.trim().toUpperCase() &&
        at != null &&
        before != null &&
        at.difference(before) < const Duration(minutes: 5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (newDay) DayDivider(day: dateOnly(at)),
        _message(message, grouped: grouped),
      ],
    );
  }

  Widget _message(TaskChatMessage message, {required bool grouped}) {
    final note = message.note;
    final author = note.authorName.trim().isEmpty
        ? note.authorId
        : note.authorName.trim();
    final when = note.createdAt == null
        ? ''
        : formatHm(note.createdAt!.toLocal());
    final me = widget.author.id.trim().toUpperCase();
    final mentionsMe = message.mentions.any(
      (person) => me.isNotEmpty && person.id.trim().toUpperCase() == me,
    );
    return ColoredBox(
      color: mentionsMe
          ? _mentionColor.withValues(alpha: 0.08)
          : Colors.transparent,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, grouped ? 2 : 10, 20, 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 36,
              child: grouped
                  ? null
                  : ChatAvatar(
                      name: author.isEmpty ? 'Someone' : author,
                      employeeId: note.authorId,
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!grouped)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Flexible(
                            child: Text(
                              author.isEmpty ? 'Someone' : author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AlphaType.body(
                                15,
                                weight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (when.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(
                              when,
                              style: AlphaType.body(
                                12,
                                color: AlphaColors.mute,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  if (message.fromTask.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        'Note on ${message.fromTask}',
                        style: AlphaType.body(12, color: AlphaColors.mute),
                      ),
                    ),
                  if (note.text.isNotEmpty)
                    SelectableText.rich(
                      _withMentions(
                        note.text,
                        message.mentions,
                        AlphaType.body(15, height: 1.45),
                      ),
                    ),
                  for (final link in chatLinksIn(note.text).take(3))
                    ChatLinkPreviewCard(url: link),
                  if (note.files.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final file in note.files) _attachment(file),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _picker() {
    const rowHeight = 40.0;
    const visible = 5;
    final first = _highlight >= visible ? _highlight - visible + 1 : 0;
    final shown = _matches.skip(first).take(visible).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextFieldTapRegion(
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: AlphaColors.panel,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AlphaColors.line),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < shown.length; i++)
                Material(
                  color: first + i == _highlight
                      ? AlphaColors.line
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    canRequestFocus: false,
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _pick(shown[i]),
                    child: SizedBox(
                      height: rowHeight,
                      child: Row(
                        children: [
                          const SizedBox(width: 12),
                          const Icon(
                            Icons.alternate_email,
                            size: 16,
                            color: _mentionColor,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              mentionName(shown[i]),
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
          ),
        ),
      ),
    );
  }

  Widget _field() {
    final desktop = TaskChatLink.supported;
    final picking = _matches.isNotEmpty;
    final field = TextField(
      controller: _note,
      focusNode: _focus,
      autofocus: desktop,
      readOnly: _saving,
      minLines: 1,
      maxLines: 8,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      textCapitalization: TextCapitalization.sentences,
      style: AlphaType.body(15),
      decoration: InputDecoration(
        hintText: 'Message ${widget.task.heading}',
        hintStyle: AlphaType.body(15, color: AlphaColors.mute),
        filled: true,
        fillColor: Colors.transparent,
        isDense: true,
        contentPadding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
      ),
    );
    if (!desktop) return field;
    return EnterToSend(
      controller: _note,
      onSend: picking ? () => _pick(_matches[_highlight]) : _send,
      onTab: picking ? () => _pick(_matches[_highlight]) : null,
      onUp: picking ? () => _move(-1) : null,
      onDown: picking ? () => _move(1) : null,
      onEscape: picking
          ? () {
              _dismissed = _tagStart;
              _closeTags();
            }
          : null,
      child: field,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 60,
          padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AlphaColors.line)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.task.heading,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(17, weight: FontWeight.w800),
                    ),
                    Text(
                      'Chats',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(12, color: AlphaColors.mute),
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
        Expanded(
          child: _loading
              ? const Center(
                  child: CircularProgressIndicator(color: AlphaColors.white),
                )
              : _messages.isEmpty
              ? Center(
                  child: Text(
                    _failed ? 'Chats were not loaded.' : 'No messages yet.',
                    style: AlphaType.body(14, color: AlphaColors.mute),
                  ),
                )
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.only(top: 8, bottom: 8),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) {
                    final at = _messages.length - 1 - index;
                    return _entry(
                      _messages[at],
                      at > 0 ? _messages[at - 1] : null,
                    );
                  },
                ),
        ),
        if (!widget.readOnly) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AlphaColors.ink,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AlphaColors.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_matches.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                      child: _picker(),
                    ),
                  _field(),
                  if (_pending.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final file in _pending)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    6,
                                    4,
                                    6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AlphaColors.panel,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: AlphaColors.line),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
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
                                            visualDensity:
                                                VisualDensity.compact,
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
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
                      child: Text(
                        _error!,
                        style: AlphaType.body(13, color: AlphaColors.warning),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Attach a file',
                          onPressed: _saving ? null : _pickFiles,
                          icon: const Icon(
                            Icons.add_circle_outline,
                            size: 20,
                            color: AlphaColors.mist,
                          ),
                        ),
                        if (_note.people.isNotEmpty)
                          IconButton(
                            tooltip: 'Tag someone',
                            onPressed: _saving ? null : _startMention,
                            icon: const Icon(
                              Icons.alternate_email,
                              size: 20,
                              color: AlphaColors.mist,
                            ),
                          ),
                        const Spacer(),
                        Tooltip(
                          message: 'Send',
                          child: Material(
                            color: AlphaColors.white,
                            borderRadius: BorderRadius.circular(8),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: _saving ? null : _send,
                              child: SizedBox(
                                width: 36,
                                height: 32,
                                child: _saving
                                    ? const Padding(
                                        padding: EdgeInsets.all(9),
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: AlphaColors.mist,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.send,
                                        size: 16,
                                        color: AlphaColors.black,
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
        ],
      ],
    );
  }
}

/// The Chats button, with a live count of messages not seen yet.
class TaskChatButton extends StatefulWidget {
  const TaskChatButton({
    super.key,
    required this.task,
    required this.employeeId,
    required this.onOpen,
    this.store = const TaskChatDirectory(),
  });

  final ProjectTask task;
  final String employeeId;
  final Future<void> Function() onOpen;
  final TaskChatStore store;

  @override
  State<TaskChatButton> createState() => TaskChatButtonState();
}

class TaskChatButtonState extends State<TaskChatButton> {
  StreamSubscription<List<TaskChatMessage>>? _messagesWatch;
  StreamSubscription<DateTime?>? _seenWatch;
  List<TaskChatMessage> _messages = const [];
  DateTime? _seen;
  bool _seenLoaded = false;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(TaskChatButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (taskChatKey(oldWidget.task) == taskChatKey(widget.task) &&
        oldWidget.employeeId == widget.employeeId) {
      return;
    }
    _stop();
    _messages = const [];
    _seen = null;
    _seenLoaded = false;
    _listen();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _stop() {
    _messagesWatch?.cancel();
    _seenWatch?.cancel();
  }

  void _listen() {
    void failed(Object error) =>
        debugPrint('Task chat count was not loaded: $error');
    try {
      _messagesWatch = widget.store.watch(widget.task).listen((messages) {
        if (!mounted) return;
        setState(() => _messages = messages);
        if (_reading) _markSeen();
      }, onError: failed);
      _seenWatch = widget.store
          .watchSeen(widget.task, widget.employeeId)
          .listen((seen) {
            if (!mounted) return;
            setState(() {
              _seenLoaded = true;
              final current = _seen;
              if (seen != null && (current == null || seen.isAfter(current))) {
                _seen = seen;
              }
            });
          }, onError: failed);
    } on Object catch (error) {
      failed(error);
    }
  }

  void _markSeen() {
    final newest = newestTaskChat(_messages);
    final seen = _seen;
    if (newest == null || (seen != null && !newest.isAfter(seen))) return;
    setState(() => _seen = newest);
    unawaited(
      widget.store.markSeen(widget.task, widget.employeeId, newest).catchError((
        Object error,
      ) {
        debugPrint('Task chat was not marked as seen: $error');
      }),
    );
  }

  Future<void> open() async {
    if (_reading) return;
    _reading = true;
    _markSeen();
    try {
      await widget.onOpen();
    } finally {
      _reading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = _reading || !_seenLoaded
        ? 0
        : unreadTaskChats(_messages, me: widget.employeeId, seen: _seen);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Material(
          color: AlphaColors.white,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: open,
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.chat_bubble_outline,
                    size: 17,
                    color: AlphaColors.black,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Chats',
                    style: AlphaType.body(
                      14,
                      weight: FontWeight.w700,
                      color: AlphaColors.black,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (count > 0)
          Positioned(
            top: -7,
            right: -7,
            child: IgnorePointer(
              child: Semantics(
                label: '$count new messages',
                excludeSemantics: true,
                child: Container(
                  height: 24,
                  constraints: const BoxConstraints(minWidth: 24),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AlphaColors.warning,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AlphaColors.black, width: 2),
                  ),
                  child: Text(
                    count > 99 ? '99+' : '$count',
                    style: AlphaType.body(
                      11,
                      height: 1,
                      color: AlphaColors.white,
                      weight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
