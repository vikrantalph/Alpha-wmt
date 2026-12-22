import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../../data/api/gemini_api.dart';
import '../../../data/chat/chat_directory.dart';
import '../../../data/chat/chat_files.dart';
import '../../../data/chat/chat_store.dart';
import '../../../domain/models/chat.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import 'chat_message.dart';
import '../../core/widgets/ai_markdown.dart';

/// Lets a message ask the chat to open the AI helper beside the conversation.
class ChatAiScope extends InheritedWidget {
  const ChatAiScope({super.key, required this.open, required super.child});

  final ValueChanged<ChatMessage> open;

  static ChatAiScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatAiScope>();

  @override
  bool updateShouldNotify(ChatAiScope oldWidget) => open != oldWidget.open;
}

class _AiTurn {
  const _AiTurn({required this.question, required this.answer});

  final String question;
  final String answer;

  Map<String, String> toJson() => {'question': question, 'answer': answer};
}

/// A panel, styled like the thread panel, for questions about one message or file.
class ChatAiPane extends StatefulWidget {
  const ChatAiPane({
    super.key,
    required this.desk,
    required this.message,
    required this.onClose,
  });

  final ChatDirectory desk;
  final ChatMessage message;
  final VoidCallback onClose;

  @override
  State<ChatAiPane> createState() => _ChatAiPaneState();
}

class _ChatAiPaneState extends State<ChatAiPane> {
  final _question = TextEditingController();
  final _scroll = ScrollController();
  final List<_AiTurn> _turns = [];
  bool _includeConversation = true;
  bool _busy = false;
  String _streaming = '';
  String _pendingQuestion = '';
  bool _loaded = false;
  bool _showContext = false;
  String? _error;
  Map<String, Object>? _fileBlock;
  String? _fileNote;
  Future<void>? _fileLoad;

  ChatMessage get message => widget.message;

  String get _messageKey => '${message.roomId}/${message.id}';

  @override
  void initState() {
    super.initState();
    _restore();
    if (message.hasMedia) _fileLoad = _loadFile();
  }

  @override
  void dispose() {
    _question.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final saved = await ChatStore.loadAiHelper(widget.desk.me, _messageKey);
    if (!mounted) return;
    if (saved != null) {
      try {
        final raw = jsonDecode(saved);
        if (raw is Map) {
          _includeConversation = raw['include_conversation'] != false;
          final turns = raw['turns'];
          if (turns is List) {
            for (final item in turns) {
              if (item is! Map) continue;
              _turns.add(
                _AiTurn(
                  question: item['question']?.toString() ?? '',
                  answer: item['answer']?.toString() ?? '',
                ),
              );
            }
          }
        }
      } on Object {
        // A damaged saved conversation starts again.
      }
    }
    setState(() => _loaded = true);
    _scrollToEnd();
  }

  Future<void> _save() {
    return ChatStore.saveAiHelper(
      widget.desk.me,
      _messageKey,
      jsonEncode({
        'include_conversation': _includeConversation,
        'turns': [for (final turn in _turns) turn.toJson()],
      }),
    );
  }

  Future<void> _loadFile() async {
    final file = await ChatFiles.fetch(message, chatDatabaseUrl);
    if (file == null) {
      _fileNote = 'The file could not be read, so AI only sees its name.';
      return;
    }
    final name = message.mediaName.toLowerCase();
    final bytes = await file.readAsBytes();
    final mime = _mime(name);
    if (mime == null) {
      if (_isText(name)) {
        try {
          final text = utf8.decode(bytes, allowMalformed: true);
          final clipped = text.length > 60000 ? text.substring(0, 60000) : text;
          _fileBlock = {
            'type': 'text',
            'text':
                'Contents of the attached file ${message.mediaName}:\n$clipped',
          };
          return;
        } on Object {
          // Fall through to the name-only note.
        }
      }
      _fileNote =
          'AI cannot open this file type, so it only sees the file name.';
      return;
    }
    if (bytes.length > 15 * 1024 * 1024) {
      _fileNote =
          'This file is too large to send to AI, so it only sees its name.';
      return;
    }
    _fileBlock = {
      'type': mime.startsWith('image/') ? 'image' : 'document',
      'data': base64Encode(bytes),
      'mime_type': mime,
    };
  }

  static bool _isText(String name) {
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
    return endings.any(name.endsWith);
  }

  static String? _mime(String name) {
    if (name.endsWith('.png')) return 'image/png';
    if (name.endsWith('.jpg') || name.endsWith('.jpeg')) return 'image/jpeg';
    if (name.endsWith('.webp')) return 'image/webp';
    if (name.endsWith('.gif')) return 'image/gif';
    if (name.endsWith('.bmp')) return 'image/bmp';
    if (name.endsWith('.heic')) return 'image/heic';
    if (name.endsWith('.pdf')) return 'application/pdf';
    if (name.endsWith('.csv')) return 'text/csv';
    if (name.endsWith('.docx')) {
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    }
    if (name.endsWith('.xlsx')) {
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    }
    if (name.endsWith('.pptx')) {
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    }
    return null;
  }

  List<ChatMessage> _conversation() {
    final desk = widget.desk;
    final List<ChatMessage> source;
    if (message.inThread) {
      source = [
        for (final item in desk.visibleTop)
          if (item.id == message.threadId) item,
        ...desk.visibleThread(message.threadId),
      ];
    } else {
      source = desk.visibleTop;
    }
    final visible = [
      for (final item in source)
        if (!item.system && !desk.isHidden(item)) item,
    ];
    var index = visible.indexWhere((item) => item.id == message.id);
    if (index < 0) return [message];
    final start = (index - 20).clamp(0, visible.length);
    final end = (index + 11).clamp(0, visible.length);
    return visible.sublist(start, end);
  }

  String _line(ChatMessage item) {
    final who = item.senderName.isEmpty ? item.senderId : item.senderName;
    final when = item.at == 0
        ? ''
        : formatHm(DateTime.fromMillisecondsSinceEpoch(item.at));
    final content = [
      if (item.text.trim().isNotEmpty) item.text.trim(),
      if (item.hasMedia)
        '[File: ${item.mediaName.isEmpty ? 'attachment' : item.mediaName}]',
    ].join(' ');
    final selected = item.id == message.id ? '  <-- selected' : '';
    return '[$when] $who: $content$selected';
  }

  String _contextText() {
    final buffer = StringBuffer()
      ..writeln(
        'You are an AI helper inside a workplace chat. '
        'Answer questions about the selected message or file. '
        'Use the conversation context when it helps. '
        'If the answer is not in the message, file, or conversation, say so. '
        'Keep answers clear and concise. '
        'Format the answer with Markdown: use headings, bold text, '
        'bullet or numbered lists, and tables when they make it clearer.',
      )
      ..writeln()
      ..writeln('Selected message:')
      ..writeln(_line(message));
    if (message.hasMedia) {
      buffer.writeln(
        'Selected file: ${message.mediaName.isEmpty ? 'attachment' : message.mediaName}',
      );
      if (_fileNote != null) buffer.writeln(_fileNote);
    }
    if (_includeConversation) {
      buffer
        ..writeln()
        ..writeln('Conversation around the selected message:');
      for (final item in _conversation()) {
        buffer.writeln(_line(item));
      }
    }
    if (_turns.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('Earlier questions in this AI helper conversation:');
      for (final turn in _turns) {
        buffer
          ..writeln('User: ${turn.question}')
          ..writeln('AI: ${turn.answer}');
      }
    }
    return buffer.toString();
  }

  Future<void> _ask([String? suggestion]) async {
    final question = (suggestion ?? _question.text).trim();
    if (question.isEmpty || _busy || !_loaded) return;
    setState(() {
      _busy = true;
      _error = null;
      _streaming = '';
      _pendingQuestion = question;
    });
    _scrollToEnd();
    if (_fileLoad != null) await _fileLoad;
    final prompt = '${_contextText()}\nQuestion: $question';
    final file = _fileBlock;
    final input = file == null
        ? prompt
        : [
            {'type': 'text', 'text': prompt},
            file,
          ];
    try {
      final answer = await GeminiApi.ask(
        input,
        onUpdate: (text) {
          if (!mounted) return;
          setState(() => _streaming = text);
          _scrollToEnd();
        },
      );
      if (!mounted) return;
      setState(() {
        _turns.add(_AiTurn(question: question, answer: answer));
        _streaming = '';
        _pendingQuestion = '';
        _busy = false;
        if (suggestion == null) _question.clear();
      });
      await _save();
      _scrollToEnd();
    } on GeminiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _streaming = '';
        _error = error.message;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _streaming = '';
        _error = 'AI could not answer. Try again.';
      });
    }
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

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AlphaColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AlphaColors.line),
        ),
        title: Text(
          'Clear this AI conversation?',
          style: AlphaType.body(18, weight: FontWeight.w800),
        ),
        content: Text(
          'The questions and answers about this message are removed from this device.',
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
      _turns.clear();
      _error = null;
    });
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.desk.opened;
    return ColoredBox(
      color: AlphaColors.black,
      child: Column(
        children: [
          Container(
            height: 60,
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AlphaColors.line)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.auto_awesome_outlined,
                  size: 18,
                  color: AlphaColors.white,
                ),
                const SizedBox(width: 8),
                Text(
                  'AI helper',
                  style: AlphaType.body(17, weight: FontWeight.w800),
                ),
                if (room != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      room.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(13, color: AlphaColors.mute),
                    ),
                  ),
                ],
                const Spacer(),
                IconButton(
                  tooltip: 'Context',
                  onPressed: () => setState(() => _showContext = !_showContext),
                  icon: Icon(
                    Icons.tune,
                    color: _showContext ? AlphaColors.white : AlphaColors.mist,
                  ),
                ),
                IconButton(
                  tooltip: 'Close AI helper',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close, color: AlphaColors.white),
                ),
              ],
            ),
          ),
          if (_showContext)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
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
                    value: _includeConversation,
                    onChanged: (value) {
                      setState(() => _includeConversation = value);
                      _save();
                    },
                    title: Text(
                      'Include conversation around this message',
                      style: AlphaType.body(14),
                    ),
                    subtitle: Text(
                      _includeConversation
                          ? 'Nearby messages are sent with each question.'
                          : 'Only the selected message or file is sent.',
                      style: AlphaType.body(12, color: AlphaColors.mute),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _turns.isEmpty || _busy ? null : _clear,
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: Text(
                        'Clear AI conversation',
                        style: AlphaType.body(13),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              children: [
                Text(
                  'SELECTED',
                  style: AlphaType.mark(
                    10,
                    color: AlphaColors.mute,
                    tracking: 1.8,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AlphaColors.panel,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AlphaColors.line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          ChatAvatar(
                            name: message.senderName.isEmpty
                                ? message.senderId
                                : message.senderName,
                            size: 24,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              message.senderName.isEmpty
                                  ? message.senderId
                                  : message.senderName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AlphaType.body(
                                14,
                                weight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (message.at > 0)
                            Text(
                              formatHm(
                                DateTime.fromMillisecondsSinceEpoch(message.at),
                              ),
                              style: AlphaType.body(
                                12,
                                color: AlphaColors.mute,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (message.hasMedia)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              Icon(
                                message.isImage
                                    ? Icons.image_outlined
                                    : Icons.insert_drive_file_outlined,
                                size: 18,
                                color: AlphaColors.mist,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  message.mediaName.isEmpty
                                      ? 'File'
                                      : message.mediaName,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AlphaType.body(14),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (message.text.trim().isNotEmpty)
                        Text(
                          message.text.trim(),
                          style: AlphaType.body(14, height: 1.4),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (_turns.isEmpty && !_busy)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          message.hasMedia
                              ? 'Ask anything about this file.'
                              : 'Ask anything about this message.',
                          style: AlphaType.body(14, color: AlphaColors.mist),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final suggestion
                                in message.hasMedia
                                    ? const [
                                        'Summarize this file',
                                        'What is important in this file?',
                                      ]
                                    : const [
                                        'Summarize this message',
                                        'Explain this message',
                                        'Suggest a reply',
                                      ])
                              ActionChip(
                                label: Text(suggestion),
                                backgroundColor: AlphaColors.panel,
                                side: const BorderSide(color: AlphaColors.line),
                                labelStyle: AlphaType.body(13),
                                onPressed: _loaded
                                    ? () => _ask(suggestion)
                                    : null,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                for (final turn in _turns) ...[
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8, left: 36),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: AlphaColors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        turn.question,
                        style: AlphaType.body(14, color: AlphaColors.black),
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 14, right: 24),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: AlphaColors.panel,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AlphaColors.line),
                      ),
                      child: AiMarkdown(text: turn.answer, fontSize: 14),
                    ),
                  ),
                ],
                if (_busy) ...[
                  if (_pendingQuestion.isNotEmpty)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8, left: 36),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: AlphaColors.white,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          _pendingQuestion,
                          style: AlphaType.body(14, color: AlphaColors.black),
                        ),
                      ),
                    ),
                  if (_streaming.trim().isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 14, right: 24),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: AlphaColors.panel,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AlphaColors.line),
                        ),
                        child: AiMarkdown(text: _streaming, fontSize: 14),
                      ),
                    )
                  else
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AlphaColors.mist,
                            ),
                          ),
                          SizedBox(width: 10),
                          Text('Thinking…'),
                        ],
                      ),
                    ),
                ],
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _error!,
                      style: AlphaType.body(13, color: AlphaColors.warning),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AlphaColors.ink,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AlphaColors.line),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _question,
                      enabled: !_busy,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _ask(),
                      style: AlphaType.body(15),
                      decoration: InputDecoration(
                        hintText: message.hasMedia
                            ? 'Ask about this file…'
                            : 'Ask about this message…',
                        hintStyle: AlphaType.body(15, color: AlphaColors.mute),
                        filled: true,
                        fillColor: Colors.transparent,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.fromLTRB(
                          14,
                          12,
                          8,
                          12,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 6, 6, 6),
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _question,
                      builder: (context, value, _) {
                        final ready =
                            value.text.trim().isNotEmpty && !_busy && _loaded;
                        return Material(
                          color: ready ? AlphaColors.white : AlphaColors.ghost,
                          borderRadius: BorderRadius.circular(8),
                          child: InkWell(
                            onTap: ready ? _ask : null,
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              width: 36,
                              height: 32,
                              child: Icon(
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
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
