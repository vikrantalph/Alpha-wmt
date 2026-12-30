import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/ai/alpha_ai_profile.dart';
import '../../../data/ai/alpha_ai_store.dart';
import '../../../data/api/gemini_api.dart';
import '../../../domain/models/workforce.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import '../../core/widgets/ai_markdown.dart';
import '../../core/widgets/enter_to_send.dart';
import '../../core/widgets/loading_dots.dart';

class AlphaAiView extends StatefulWidget {
  const AlphaAiView({super.key});

  @override
  State<AlphaAiView> createState() => _AlphaAiViewState();
}

class _PendingFile {
  const _PendingFile(this.name, this.bytes);

  final String name;
  final Uint8List bytes;
}

class _AlphaAiViewState extends State<AlphaAiView> with ReloadOnRefresh {
  final _input = TextEditingController();
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final List<AlphaAiChat> _chats = [];
  final List<_PendingFile> _files = [];
  final Set<String> _busy = {};
  final Map<String, String> _streaming = {};
  String _employeeId = '';
  String? _openId;
  bool _loaded = false;
  bool _showListOnNarrow = true;
  bool _contextOpen = false;
  String? _storageError;
  Future<void> _writes = Future.value();

  static const _contextChars = 24000;
  static const _maxFileBytes = 10 * 1024 * 1024;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final id = SessionScope.of(context).account?.employeeId ?? '';
    if (id == _employeeId && _loaded) return;
    if (id == _employeeId && _loading) return;
    _employeeId = id;
    _load();
  }

  bool _loading = false;

  @override
  Future<void> reloadView() => _load();

  Future<void> _load() async {
    _loading = true;
    final chats = await AlphaAiStore.load(_employeeId);
    var interrupted = false;
    for (final chat in chats) {
      if (chat.messages.isEmpty) continue;
      final last = chat.messages.last;
      if (last.fromUser && !last.failed) {
        last
          ..failed = true
          ..error = 'The answer was interrupted. You can retry.';
        interrupted = true;
      }
    }
    if (interrupted) await AlphaAiStore.save(_employeeId, chats);
    if (!mounted) return;
    setState(() {
      _chats
        ..clear()
        ..addAll(chats);
      _loaded = true;
      _loading = false;
      // Each visit to Alpha AI starts with no chat open.
      if (_openId != null && !_chats.any((chat) => chat.id == _openId)) {
        _openId = null;
      }
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  AlphaAiChat? get _open {
    for (final chat in _chats) {
      if (chat.id == _openId) return chat;
    }
    return null;
  }

  Future<void> _persist() {
    final snapshot = [..._chats];
    _writes = _writes.then((_) async {
      final saved = await AlphaAiStore.save(_employeeId, snapshot);
      if (!mounted) return;
      setState(() {
        _storageError = saved
            ? null
            : 'This chat could not be saved on this device.';
      });
    });
    return _writes;
  }

  void _sort() {
    _chats.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  AlphaAiChat _newChat() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final chat = AlphaAiChat(
      id: 'ai_$now',
      title: 'New chat',
      createdAt: now,
      updatedAt: now,
    );
    setState(() {
      _chats.insert(0, chat);
      _openId = chat.id;
      _showListOnNarrow = false;
      _files.clear();
      _input.clear();
      _contextOpen = false;
    });
    _persist();
    return chat;
  }

  void _select(AlphaAiChat chat) {
    setState(() {
      _openId = chat.id;
      _showListOnNarrow = false;
      _files.clear();
      _input.clear();
      _contextOpen = false;
    });
    _scrollToEnd();
  }

  Future<void> _rename(AlphaAiChat chat) async {
    final field = TextEditingController(text: chat.title);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AlphaColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AlphaColors.line),
        ),
        title: Text(
          'Rename chat',
          style: AlphaType.body(18, weight: FontWeight.w800),
        ),
        content: TextField(
          controller: field,
          autofocus: true,
          maxLength: 80,
          style: AlphaType.body(15),
          decoration: const InputDecoration(hintText: 'Chat name'),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('CANCEL', style: AlphaType.mark(12, tracking: 1.2)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(field.text),
            child: Text('SAVE', style: AlphaType.mark(12, tracking: 1.2)),
          ),
        ],
      ),
    );
    field.dispose();
    final title = name?.trim() ?? '';
    if (title.isEmpty || !mounted) return;
    setState(() => chat.title = title);
    await _persist();
  }

  Future<void> _delete(AlphaAiChat chat) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AlphaColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AlphaColors.line),
        ),
        title: Text(
          'Delete this chat?',
          style: AlphaType.body(18, weight: FontWeight.w800),
        ),
        content: Text(
          '"${chat.title}" and its messages will be removed from this device.',
          style: AlphaType.body(14, color: AlphaColors.mist),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('KEEP', style: AlphaType.mark(12, tracking: 1.2)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              'DELETE',
              style: AlphaType.mark(
                12,
                color: AlphaColors.warning,
                tracking: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _chats.removeWhere((item) => item.id == chat.id);
      if (_openId == chat.id) {
        _openId = _chats.isEmpty ? null : _chats.first.id;
      }
    });
    await _persist();
    await AlphaAiStore.removeFiles(_employeeId, chat.id);
  }

  Future<void> _clearMessages(AlphaAiChat chat) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AlphaColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AlphaColors.line),
        ),
        title: Text(
          'Clear messages?',
          style: AlphaType.body(18, weight: FontWeight.w800),
        ),
        content: Text(
          'All messages and saved context in this chat will be removed from this device.',
          style: AlphaType.body(14, color: AlphaColors.mist),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('KEEP', style: AlphaType.mark(12, tracking: 1.2)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              'CLEAR',
              style: AlphaType.mark(
                12,
                color: AlphaColors.warning,
                tracking: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      chat.messages.clear();
      chat.summary = '';
      chat.updatedAt = DateTime.now().millisecondsSinceEpoch;
    });
    await _persist();
    await AlphaAiStore.removeFiles(_employeeId, chat.id);
  }

  Future<void> _pickFiles() async {
    try {
      final result = await FilePicker.pickFiles();
      if (!mounted) return;
      final added = <_PendingFile>[];
      var rejected = false;
      for (final file in result) {
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;
        if (bytes.length > _maxFileBytes) {
          rejected = true;
          continue;
        }
        added.add(_PendingFile(file.name, bytes));
      }
      if (!mounted) return;
      setState(() => _files.addAll(added));
      if (rejected) {
        _note('Files larger than 10 MB cannot be sent to Alpha AI.');
      }
    } on Object {
      if (mounted) _note('The file could not be opened.');
    }
  }

  void _note(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(message, style: AlphaType.body(14)),
      ),
    );
  }

  Future<void> _send({AlphaAiMessage? retry}) async {
    var chat = _open;
    final text = retry?.text ?? _input.text.trim();
    final pending = retry == null ? [..._files] : const <_PendingFile>[];
    if (retry == null && text.isEmpty && pending.isEmpty) return;
    final profile = _profile();
    chat ??= _newChat();
    if (_busy.contains(chat.id)) return;
    final target = chat;

    setState(() => _busy.add(target.id));

    AlphaAiMessage question;
    if (retry != null) {
      question = retry;
      question
        ..failed = false
        ..error = '';
    } else {
      final attachments = <AlphaAiAttachment>[];
      for (final file in pending) {
        final saved = await AlphaAiStore.keepFile(
          employeeId: _employeeId,
          chatId: target.id,
          name: file.name,
          bytes: file.bytes,
        );
        attachments.add(
          saved ??
              AlphaAiAttachment(
                name: file.name,
                path: '',
                size: file.bytes.length,
              ),
        );
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      question = AlphaAiMessage(
        id: 'q_$now',
        fromUser: true,
        text: text,
        at: now,
        attachments: attachments,
      );
      if (!mounted) return;
      setState(() {
        target.messages.add(question);
        if (target.title == 'New chat') {
          final source = text.isNotEmpty
              ? text
              : attachments.isEmpty
              ? 'New chat'
              : attachments.first.name;
          final single = source.replaceAll(RegExp(r'\s+'), ' ').trim();
          target.title = single.length > 42
              ? '${single.substring(0, 42)}…'
              : single;
        }
        target.updatedAt = now;
        _input.clear();
        _files.clear();
        _sort();
      });
    }
    await _persist();
    _scrollToEnd();

    try {
      final input = await _request(target, question, pending, profile);
      final answer = await GeminiApi.ask(
        input,
        onUpdate: (text) {
          _streaming[target.id] = text;
          if (!mounted) return;
          setState(() {});
          if (_open?.id == target.id) _scrollToEnd();
        },
      );
      _streaming.remove(target.id);
      if (!_chats.any((item) => item.id == target.id)) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (!mounted) {
        target.messages.add(
          AlphaAiMessage(id: 'a_$now', fromUser: false, text: answer, at: now),
        );
        target.updatedAt = now;
        await AlphaAiStore.save(_employeeId, [..._chats]);
        return;
      }
      setState(() {
        target.messages.add(
          AlphaAiMessage(id: 'a_$now', fromUser: false, text: answer, at: now),
        );
        target.updatedAt = now;
        _busy.remove(target.id);
        _sort();
      });
      await _persist();
      _scrollToEnd();
    } on Object catch (error) {
      final message = error is GeminiException
          ? error.message
          : 'Alpha AI could not answer. Try again.';
      if (!_chats.any((item) => item.id == target.id)) return;
      _streaming.remove(target.id);
      question
        ..failed = true
        ..error = message;
      if (mounted) {
        setState(() => _busy.remove(target.id));
      } else {
        _busy.remove(target.id);
      }
      await _persist();
    } finally {
      _busy.remove(target.id);
      if (mounted) setState(() {});
    }
  }

  String _profile() {
    final session = SessionScope.of(context);
    final account = session.account;
    if (account == null) return '';
    final open = [
      for (final task in session.myTasks)
        if (!task.done && session.onDesk(task)) task,
    ];
    return alphaAiProfile(
      name: account.name,
      now: DateTime.now(),
      department: session.department,
      admin: session.isAdmin,
      leads: session.careDepartmentNames,
      openTasks: [
        for (final priority in TaskPriority.values)
          ...open.where((task) => task.priority == priority),
      ],
    );
  }

  Future<Object> _request(
    AlphaAiChat chat,
    AlphaAiMessage question,
    List<_PendingFile> pending,
    String profile,
  ) async {
    final buffer = StringBuffer()
      ..writeln(
        'You are Alpha AI, the assistant inside The Alpha Agency workforce app. '
        'Answer the user helpfully, accurately, and clearly. '
        'Use the earlier conversation in this chat when it is relevant. '
        'If you do not know something, say so. '
        'Reply in the language the user uses. '
        'Format the answer with Markdown: use headings, bold text, '
        'bullet or numbered lists, and tables when they make it clearer.',
      );
    if (profile.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(profile);
    }

    final blocks = <Map<String, Object>>[];
    if (chat.rememberContext) {
      final earlier = [
        for (final message in chat.messages)
          if (message.id != question.id && !message.failed) message,
      ];
      final lines = <String>[];
      for (final message in earlier) {
        final who = message.fromUser ? 'User' : 'Alpha AI';
        final files = message.attachments.isEmpty
            ? ''
            : ' [Attached: ${message.attachments.map((file) => file.name).join(', ')}]';
        lines.add('$who: ${message.text}$files');
      }
      var history = lines.join('\n');
      if (history.length > _contextChars) {
        final older = history.substring(0, history.length - _contextChars);
        final clippedOlder = older.length > 3000
            ? older.substring(older.length - 3000)
            : older;
        chat.summary = clippedOlder;
        history = history.substring(history.length - _contextChars);
      }
      if (chat.summary.trim().isNotEmpty) {
        buffer
          ..writeln()
          ..writeln('Earlier part of this chat:')
          ..writeln(chat.summary.trim());
      }
      if (history.trim().isNotEmpty) {
        buffer
          ..writeln()
          ..writeln('Conversation so far:')
          ..writeln(history);
      }

      // Include recent text files from earlier turns so follow-up questions
      // can still refer to them.
      var included = 0;
      for (final message in earlier.reversed) {
        for (final file in message.attachments.reversed) {
          if (included >= 3 || !_isText(file.name) || file.path.isEmpty) {
            continue;
          }
          final content = await _readText(file.path);
          if (content == null) continue;
          buffer
            ..writeln()
            ..writeln('Earlier attached file ${file.name}:')
            ..writeln(content);
          included++;
        }
      }
    }

    buffer
      ..writeln()
      ..writeln(
        'User: ${question.text.trim().isEmpty ? 'Please look at the attached file.' : question.text.trim()}',
      );

    final currentFiles = <AlphaAiAttachment>[...question.attachments];
    for (var index = 0; index < currentFiles.length; index++) {
      final file = currentFiles[index];
      final bytes = index < pending.length
          ? pending[index].bytes
          : await _readBytes(file.path);
      if (bytes == null) {
        buffer.writeln('Attached file ${file.name} could not be read.');
        continue;
      }
      final mime = _mime(file.name);
      if (mime != null && bytes.length <= 15 * 1024 * 1024) {
        blocks.add({
          'type': mime.startsWith('image/') ? 'image' : 'document',
          'data': base64Encode(bytes),
          'mime_type': mime,
        });
        buffer.writeln('Attached file: ${file.name}');
      } else if (_isText(file.name)) {
        var content = utf8.decode(bytes, allowMalformed: true);
        if (content.length > 60000) content = content.substring(0, 60000);
        buffer
          ..writeln('Contents of attached file ${file.name}:')
          ..writeln(content);
      } else {
        buffer.writeln(
          'Attached file ${file.name} has a type Alpha AI cannot open. Only its name is available.',
        );
      }
    }

    if (blocks.isEmpty) return buffer.toString();
    return [
      {'type': 'text', 'text': buffer.toString()},
      ...blocks,
    ];
  }

  Future<Uint8List?> _readBytes(String path) async {
    if (path.isEmpty) return null;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } on Object {
      return null;
    }
  }

  Future<String?> _readText(String path) async {
    final bytes = await _readBytes(path);
    if (bytes == null) return null;
    var text = utf8.decode(bytes, allowMalformed: true);
    if (text.length > 30000) text = text.substring(0, 30000);
    return text;
  }

  static bool _isText(String name) {
    final lower = name.toLowerCase();
    const endings = [
      '.txt',
      '.md',
      '.json',
      '.xml',
      '.html',
      '.css',
      '.js',
      '.dart',
      '.log',
      '.yaml',
      '.yml',
    ];
    return endings.any(lower.endsWith);
  }

  static String? _mime(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.bmp')) return 'image/bmp';
    if (lower.endsWith('.heic')) return 'image/heic';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.csv')) return 'text/csv';
    if (lower.endsWith('.docx')) {
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    }
    if (lower.endsWith('.xlsx')) {
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    }
    if (lower.endsWith('.pptx')) {
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    }
    return null;
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 820;
        final list = _chatList();
        final conversation = _conversation(showBack: !wide);
        if (wide) {
          return ColoredBox(
            color: AlphaColors.black,
            child: Row(
              children: [
                SizedBox(width: 280, child: list),
                const VerticalDivider(width: 1, color: AlphaColors.line),
                Expanded(child: conversation),
              ],
            ),
          );
        }
        return ColoredBox(
          color: AlphaColors.black,
          child: _showListOnNarrow || _open == null ? list : conversation,
        );
      },
    );
  }

  Widget _chatList() {
    final query = _search.text.trim().toLowerCase();
    final chats = [
      for (final chat in _chats)
        if (query.isEmpty ||
            chat.title.toLowerCase().contains(query) ||
            chat.messages.any(
              (message) => message.text.toLowerCase().contains(query),
            ))
          chat,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 16, 8),
          child: Row(
            children: [
              const Icon(
                Icons.auto_awesome_outlined,
                color: AlphaColors.white,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ALPHA',
                      style: AlphaType.mark(
                        11,
                        color: AlphaColors.mist,
                        tracking: 2,
                      ),
                    ),
                    Text('Alpha AI', style: AlphaType.display(32)),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Material(
            color: AlphaColors.white,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              onTap: _newChat,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.add, size: 18, color: AlphaColors.black),
                    const SizedBox(width: 6),
                    Text(
                      'NEW CHAT',
                      style: AlphaType.mark(
                        12,
                        color: AlphaColors.black,
                        tracking: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            style: AlphaType.body(13),
            decoration: InputDecoration(
              hintText: 'Search chats',
              hintStyle: AlphaType.body(13, color: AlphaColors.mute),
              prefixIcon: const Icon(
                Icons.search,
                size: 16,
                color: AlphaColors.mute,
              ),
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: !_loaded
              ? const Center(child: LoadingDots())
              : chats.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      _chats.isEmpty
                          ? 'Start a new chat with Alpha AI.'
                          : 'No chats match your search.',
                      textAlign: TextAlign.center,
                      style: AlphaType.body(14, color: AlphaColors.mist),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                  itemCount: chats.length,
                  itemBuilder: (context, index) {
                    final chat = chats[index];
                    final selected = chat.id == _openId;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Material(
                        color: selected
                            ? AlphaColors.panel
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          onTap: () => _select(chat),
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        chat.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AlphaType.body(
                                          14,
                                          weight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        chat.preview.replaceAll('\n', ' '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AlphaType.body(
                                          12,
                                          color: AlphaColors.mute,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (_busy.contains(chat.id))
                                  const Padding(
                                    padding: EdgeInsets.only(right: 8),
                                    child: LoadingDots(
                                      size: 4,
                                      color: AlphaColors.mist,
                                    ),
                                  ),
                                PopupMenuButton<String>(
                                  tooltip: 'Chat options',
                                  color: AlphaColors.ink,
                                  icon: const Icon(
                                    Icons.more_horiz,
                                    color: AlphaColors.mist,
                                    size: 18,
                                  ),
                                  onSelected: (value) {
                                    if (value == 'rename') _rename(chat);
                                    if (value == 'delete') _delete(chat);
                                  },
                                  itemBuilder: (context) => const [
                                    PopupMenuItem(
                                      value: 'rename',
                                      child: Text('Rename'),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text('Delete'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Text(
            'Chats are saved on this device.',
            style: AlphaType.body(11, color: AlphaColors.mute),
          ),
        ),
      ],
    );
  }

  Widget _conversation({required bool showBack}) {
    final chat = _open;
    if (chat == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.auto_awesome_outlined,
                size: 42,
                color: AlphaColors.white,
              ),
              const SizedBox(height: 14),
              Text('Ask Alpha AI', style: AlphaType.display(32)),
              const SizedBox(height: 8),
              Text(
                _chats.isEmpty
                    ? 'Start a chat to ask questions, write text, or discuss a file.'
                    : 'Pick a chat on the left, or start a new one.',
                textAlign: TextAlign.center,
                style: AlphaType.body(14, color: AlphaColors.mist),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _newChat,
                style: FilledButton.styleFrom(
                  backgroundColor: AlphaColors.white,
                  foregroundColor: AlphaColors.black,
                ),
                child: const Text('New chat'),
              ),
            ],
          ),
        ),
      );
    }
    final busy = _busy.contains(chat.id);
    return Column(
      children: [
        Container(
          height: 60,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AlphaColors.line)),
          ),
          child: Row(
            children: [
              if (showBack)
                IconButton(
                  tooltip: 'All chats',
                  onPressed: () => setState(() => _showListOnNarrow = true),
                  icon: const Icon(Icons.arrow_back, color: AlphaColors.white),
                )
              else
                const SizedBox(width: 12),
              Expanded(
                child: Text(
                  chat.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AlphaType.body(17, weight: FontWeight.w800),
                ),
              ),
              IconButton(
                tooltip: 'Context',
                onPressed: () => setState(() => _contextOpen = !_contextOpen),
                icon: Icon(
                  Icons.tune,
                  color: _contextOpen ? AlphaColors.white : AlphaColors.mist,
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Chat options',
                color: AlphaColors.ink,
                icon: const Icon(Icons.more_horiz, color: AlphaColors.white),
                onSelected: (value) {
                  if (value == 'rename') _rename(chat);
                  if (value == 'delete') _delete(chat);
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ],
          ),
        ),
        if (_contextOpen)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AlphaColors.line)),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  activeThumbColor: AlphaColors.black,
                  activeTrackColor: AlphaColors.white,
                  value: chat.rememberContext,
                  onChanged: (value) {
                    setState(() => chat.rememberContext = value);
                    _persist();
                  },
                  title: Text(
                    'Remember earlier messages',
                    style: AlphaType.body(14),
                  ),
                  subtitle: Text(
                    chat.rememberContext
                        ? 'Alpha AI uses the earlier messages in this chat.'
                        : 'Each question is answered on its own.',
                    style: AlphaType.body(12, color: AlphaColors.mute),
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: chat.messages.isEmpty || busy
                        ? null
                        : () => _clearMessages(chat),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: Text(
                      'Clear messages and context',
                      style: AlphaType.body(13),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (_storageError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              _storageError!,
              style: AlphaType.body(12, color: AlphaColors.warning),
            ),
          ),
        Expanded(
          child: chat.messages.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'What can I help with?',
                          style: AlphaType.display(30),
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final suggestion in const [
                              'Write a message to my team',
                              'Help me plan my day',
                              'Explain something simply',
                            ])
                              ActionChip(
                                label: Text(suggestion),
                                backgroundColor: AlphaColors.panel,
                                side: const BorderSide(color: AlphaColors.line),
                                labelStyle: AlphaType.body(13),
                                onPressed: busy
                                    ? null
                                    : () {
                                        _input.text = suggestion;
                                        _send();
                                      },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  itemCount: chat.messages.length + (busy ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == chat.messages.length) {
                      final partial = _streaming[chat.id] ?? '';
                      if (partial.trim().isNotEmpty) {
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 680),
                            margin: const EdgeInsets.only(
                              bottom: 12,
                              right: 40,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: AlphaColors.panel,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AlphaColors.line),
                            ),
                            child: AiMarkdown(text: partial),
                          ),
                        );
                      }
                      return const TypingBubble(label: 'Alpha AI is thinking');
                    }
                    return _message(chat, chat.messages[index], busy);
                  },
                ),
        ),
        _composer(busy),
      ],
    );
  }

  Widget _message(AlphaAiChat chat, AlphaAiMessage message, bool busy) {
    final time = message.at == 0
        ? ''
        : formatHm(DateTime.fromMillisecondsSinceEpoch(message.at));
    return Align(
      alignment: message.fromUser
          ? Alignment.centerRight
          : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 680),
        margin: EdgeInsets.only(
          bottom: 12,
          left: message.fromUser ? 40 : 0,
          right: message.fromUser ? 0 : 40,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: message.fromUser ? AlphaColors.white : AlphaColors.panel,
          borderRadius: BorderRadius.circular(16),
          border: message.fromUser ? null : Border.all(color: AlphaColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final file in message.attachments)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.attach_file,
                      size: 16,
                      color: message.fromUser
                          ? AlphaColors.black
                          : AlphaColors.mist,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(
                          13,
                          color: message.fromUser
                              ? AlphaColors.black
                              : AlphaColors.white,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (message.text.trim().isNotEmpty)
              message.fromUser
                  ? SelectableText(
                      message.text,
                      style: AlphaType.body(
                        15,
                        height: 1.45,
                        color: AlphaColors.black,
                      ),
                    )
                  : AiMarkdown(text: message.text),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (time.isNotEmpty)
                  Text(
                    time,
                    style: AlphaType.body(
                      11,
                      color: message.fromUser
                          ? AlphaColors.mute
                          : AlphaColors.mute,
                    ),
                  ),
                if (!message.fromUser && message.text.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: message.text));
                      _note('Copied.');
                    },
                    child: Icon(Icons.copy, size: 14, color: AlphaColors.mute),
                  ),
                ],
              ],
            ),
            if (message.failed) ...[
              const SizedBox(height: 6),
              Text(
                message.error.isEmpty
                    ? 'Alpha AI could not answer.'
                    : message.error,
                style: AlphaType.body(12, color: AlphaColors.warning),
              ),
              TextButton(
                onPressed: busy ? null : () => _send(retry: message),
                child: Text(
                  'RETRY',
                  style: AlphaType.mark(
                    11,
                    color: message.fromUser
                        ? AlphaColors.black
                        : AlphaColors.white,
                    tracking: 1.2,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _composer(bool busy) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AlphaColors.ink,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AlphaColors.line),
        ),
        child: Column(
          children: [
            if (_files.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var index = 0; index < _files.length; index++)
                        InputChip(
                          label: Text(
                            _files[index].name,
                            overflow: TextOverflow.ellipsis,
                          ),
                          backgroundColor: AlphaColors.panel,
                          onDeleted: busy
                              ? null
                              : () => setState(() => _files.removeAt(index)),
                        ),
                    ],
                  ),
                ),
              ),
            EnterToSend(
              controller: _input,
              onSend: _send,
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 6,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                style: AlphaType.body(15),
                decoration: InputDecoration(
                  hintText: 'Ask Alpha AI…',
                  hintStyle: AlphaType.body(15, color: AlphaColors.mute),
                  filled: true,
                  fillColor: Colors.transparent,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Attach a file',
                    onPressed: busy ? null : _pickFiles,
                    icon: const Icon(
                      Icons.attach_file,
                      size: 20,
                      color: AlphaColors.mist,
                    ),
                  ),
                  const Spacer(),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _input,
                    builder: (context, value, _) {
                      final ready =
                          !busy &&
                          (value.text.trim().isNotEmpty || _files.isNotEmpty);
                      return Material(
                        color: ready ? AlphaColors.white : AlphaColors.ghost,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          onTap: ready ? _send : null,
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 36,
                            height: 32,
                            child: busy
                                ? const Center(
                                    child: LoadingDots(
                                      size: 4,
                                      color: AlphaColors.mist,
                                    ),
                                  )
                                : Icon(
                                    Icons.send,
                                    size: 16,
                                    color: ready
                                        ? AlphaColors.black
                                        : AlphaColors.mute,
                                  ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
