import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/chat/chat_directory.dart';
import '../../../data/firestore/activity_log.dart';
import '../../../data/firestore/office_directory.dart';
import '../../../domain/models/chat.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/format.dart';
import '../../core/session_scope.dart';
import 'chat_ai_pane.dart';
import 'chat_clipboard.dart';
import 'chat_dialogs.dart';
import 'chat_link_pane.dart';
import 'chat_message.dart';
import 'chat_viewer.dart';

const _groupGap = 5 * 60 * 1000;

class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.desk, this.adminId});

  final ChatDirectory desk;

  /// Set when the signed-in person is an admin, who may view others' chats.
  final String? adminId;

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> with ReloadOnRefresh {
  final _text = TextEditingController();
  final _reply = TextEditingController();
  List<OfficePerson>? _people;
  String? _link;
  ChatMessage? _aiMessage;

  void _openAi(ChatMessage message) {
    setState(() {
      _aiMessage = message;
      _link = null;
    });
    if (desk.threadParent != null) desk.closeThread();
  }

  ChatDirectory get desk => widget.desk;

  @override
  Future<void> reloadView() => desk.refresh();

  void _openLink(String url) {
    final address = url.toLowerCase().startsWith('www.') ? 'https://$url' : url;
    setState(() {
      _link = address;
      _aiMessage = null;
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _reply.dispose();
    super.dispose();
  }

  /// Files waiting in the room composer and the thread composer.
  /// They belong to [_filesKey] and are dropped when the room or thread changes.
  List<ChatAttachment> _files = const [];
  List<ChatAttachment> _replyFiles = const [];
  String? _filesKey;
  String? _replyFilesKey;

  List<ChatAttachment> _pending({String? inThread}) {
    if (inThread == null) {
      return _filesKey == desk.openId ? _files : const [];
    }
    return _replyFilesKey == inThread ? _replyFiles : const [];
  }

  void _setPending(List<ChatAttachment> files, {String? inThread}) {
    setState(() {
      if (inThread == null) {
        _files = files;
        _filesKey = desk.openId;
      } else {
        _replyFiles = files;
        _replyFilesKey = inThread;
      }
    });
  }

  void _addPending(ChatAttachment file, {String? inThread}) {
    if (file.size <= 0 || !desk.acceptsFile(file.size)) return;
    _setPending([..._pending(inThread: inThread), file], inThread: inThread);
  }

  void _removePending(int index, {String? inThread}) {
    final files = [..._pending(inThread: inThread)];
    if (index < 0 || index >= files.length) return;
    final removed = files.removeAt(index);
    _setPending(files, inThread: inThread);
    unawaited(
      File(removed.path).delete().then<void>((_) {}, onError: (Object _) {}),
    );
  }

  Future<void> _send({String? inThread}) async {
    final field = inThread == null ? _text : _reply;
    final text = field.text;
    final files = _pending(inThread: inThread);
    if (text.trim().isEmpty && files.isEmpty) return;
    field.clear();
    _setPending(const [], inThread: inThread);
    final room = desk.opened;
    if (room != null && text.contains('@')) {
      unawaited(_logMentions(room, text));
    }
    if (files.isEmpty) {
      await desk.sendText(text, inThread: inThread);
      return;
    }
    for (var index = 0; index < files.length; index++) {
      await desk.sendFile(
        name: files[index].name,
        path: files[index].path,
        caption: index == files.length - 1 ? text : '',
        inThread: inThread,
        quality: files[index].quality,
      );
    }
  }

  /// Lets everyone tagged with `@` find the message in Activity.
  Future<void> _logMentions(ChatRoom room, String text) async {
    final account = SessionScope.of(context).account;
    if (account == null) return;
    final myId = account.employeeId.trim().toUpperCase();
    final myName = account.name.trim().isEmpty ? myId : account.name.trim();
    final people = await _loadPeople();
    final tagged = [
      for (final person in ActivityLog.mentioned(text, people))
        if (person.employeeId.trim().toUpperCase() != myId) person,
    ];
    if (tagged.isEmpty) return;
    final body = text.trim();
    final short = body.length > 120 ? '${body.substring(0, 120)}…' : body;
    final where = room.isChannel ? 'in ${room.title}' : 'in a message';
    await ActivityLog.recordAll([
      for (final person in tagged)
        ActivityEntry(
          kind: ActivityKind.mention,
          text: '$myName mentioned you $where: $short',
          actorId: myId,
          actorName: myName,
          targetId: person.employeeId,
          targetName: person.name,
          ref: '$chatRef${room.id}',
        ),
    ]);
  }

  Future<void> _pick({String? inThread}) async {
    try {
      final picked = await FilePicker.pickFiles();
      for (final file in picked) {
        final size = await file.length() ?? file.lengthSync() ?? 0;
        if (!desk.acceptsFile(size)) continue;
        final path = await _copyForUpload(file.name, file.readAsByteStream());
        if (!mounted) return;
        _addPending(
          ChatAttachment(name: file.name, path: path, size: size),
          inThread: inThread,
        );
      }
    } on Object catch (error) {
      debugPrint('File was not picked: $error');
    }
  }

  Future<void> _drop(List<DropItem> files, {String? inThread}) async {
    for (final file in files) {
      final source = File(file.path);
      if (await FileSystemEntity.isDirectory(file.path)) continue;
      final size = await source.length();
      if (!desk.acceptsFile(size)) continue;
      final path = await _copyForUpload(file.name, source.openRead());
      if (!mounted) return;
      _addPending(
        ChatAttachment(name: file.name, path: path, size: size),
        inThread: inThread,
      );
    }
  }

  /// Attaches a copied image or file from the Windows or macOS clipboard.
  Future<bool> _pasteClipboard({String? inThread}) async {
    if (!chatDesktopClipboard) return false;
    final files = await readChatClipboardFiles();
    if (files.isEmpty) return false;
    for (final file in files) {
      if (!desk.acceptsFile(file.size)) continue;
      final path = await _copyForUpload(file.name, File(file.path).openRead());
      if (!mounted) return true;
      _addPending(
        ChatAttachment(name: file.name, path: path, size: file.size),
        inThread: inThread,
      );
    }
    return true;
  }

  /// Copies a selected file into the app so it can still be read when sent.
  Future<String> _copyForUpload(String name, Stream<List<int>> data) async {
    final dir = await getTemporaryDirectory();
    final folder = Directory('${dir.path}/chat_uploads');
    if (!await folder.exists()) await folder.create(recursive: true);
    final safe = name.replaceAll(RegExp(r'[^\w.\- ]'), '_');
    final target = File(
      '${folder.path}/${DateTime.now().microsecondsSinceEpoch}_${safe.isEmpty ? 'file' : safe}',
    );
    final sink = target.openWrite();
    try {
      await sink.addStream(data);
    } finally {
      await sink.close();
    }
    return target.path;
  }

  Future<void> _newDirect() async {
    final people = await _loadPeople();
    if (!mounted) return;
    final picked = await showDialog<OfficePerson>(
      context: context,
      builder: (context) =>
          PeopleDialog(people: people, me: desk.me, includeNotes: true),
    );
    if (picked == null) return;
    await desk.startDirect(employeeId: picked.employeeId, name: picked.name);
  }

  bool _openingViewer = false;

  Future<void> _viewChats(String adminId) async {
    if (_openingViewer) return;
    _openingViewer = true;
    try {
      await openChatViewer(context, adminId: adminId, people: _loadPeople());
    } finally {
      _openingViewer = false;
    }
  }

  Future<List<OfficePerson>> _loadPeople() async {
    try {
      _people ??= await OfficeDirectory.people();
    } on Object catch (error) {
      debugPrint('People were not read: $error');
    }
    return _people ?? const [];
  }

  Future<void> _newChannel() async {
    final people = await _loadPeople();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => ChannelDialog(
        people: people,
        me: desk.me,
        onCreate: (name, topic, private, invite) => desk.createChannel(
          name: name,
          topic: topic,
          private: private,
          invite: invite,
        ),
      ),
    );
  }

  Future<void> _showMembers(ChatRoom room) async {
    if (desk.readOnly) {
      return showDialog<void>(
        context: context,
        builder: (context) => MembersDialog(
          name: room.name,
          listenable: desk,
          members: () => desk.members,
          online: () => desk.online,
          me: '',
        ),
      );
    }
    final people = await _loadPeople();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => MembersDialog(
        name: room.name,
        listenable: desk,
        members: () => desk.members,
        online: () => desk.online,
        me: desk.me,
        onAdd: () async {
          final person = await showDialog<OfficePerson>(
            context: dialog,
            builder: (context) => PeopleDialog(
              people: people,
              me: desk.me,
              title: 'ADD TO ${room.name.toUpperCase()}',
              exclude: desk.members.keys.toSet(),
            ),
          );
          if (person == null) return;
          await desk.addMember(
            employeeId: person.employeeId,
            name: person.name,
          );
        },
        onRemove: (id, name) async {
          final leaving = id == desk.me;
          final ok = await showDialog<bool>(
            context: dialog,
            builder: (context) => AlertDialog(
              backgroundColor: AlphaColors.black,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: const BorderSide(color: AlphaColors.line),
              ),
              title: Text(
                leaving ? 'Leave ${room.name}?' : 'Remove $name?',
                style: AlphaType.body(18, weight: FontWeight.w800),
              ),
              content: Text(
                leaving
                    ? 'You will not see this channel until a member adds you back.'
                    : '$name will no longer see this channel.',
                style: AlphaType.body(14, color: AlphaColors.mist),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(
                    'CANCEL',
                    style: AlphaType.mark(
                      12,
                      color: AlphaColors.mist,
                      tracking: 1.2,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(
                    leaving ? 'LEAVE' : 'REMOVE',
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
          if (ok != true) return;
          if (leaving && dialog.mounted) Navigator.of(dialog).pop();
          await desk.removeMember(id);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final adminId = widget.adminId;
    return ChatAiScope(
      open: _openAi,
      child: ChatLinkScope(
        open: _openLink,
        child: ListenableBuilder(
          listenable: desk,
          builder: (context, _) => LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final sidebar = _Sidebar(
                desk: desk,
                onNewDirect: desk.readOnly ? null : _newDirect,
                onNewChannel: desk.readOnly ? null : _newChannel,
                onViewChats: adminId == null || desk.readOnly
                    ? null
                    : () => _viewChats(adminId),
              );
              final room = desk.opened;
              final parent = desk.threadParent;
              final conversation = room == null
                  ? _Welcome(desk: desk)
                  : _Conversation(
                      key: ValueKey(room.id),
                      desk: desk,
                      room: room,
                      text: _text,
                      showBack: width < 760,
                      onMembers: () => _showMembers(room),
                      onSend: () => _send(),
                      onPick: () => _pick(),
                      onDrop: (files) => _drop(files),
                      onPasteClipboard: () => _pasteClipboard(),
                      attachments: _pending(),
                      onRemove: (index) => _removePending(index),
                    );
              final link = _link;
              final aiMessage = _aiMessage;
              if (aiMessage != null &&
                  (aiMessage.roomId != room?.id || parent != null)) {
                _aiMessage = null;
              }
              final Widget? thread =
                  aiMessage != null &&
                      aiMessage.roomId == room?.id &&
                      parent == null
                  ? ChatAiPane(
                      key: ValueKey('ai-${aiMessage.roomId}-${aiMessage.id}'),
                      desk: desk,
                      message: aiMessage,
                      onClose: () => setState(() => _aiMessage = null),
                    )
                  : link != null
                  ? ChatLinkPane(
                      key: ValueKey('link-$link'),
                      url: link,
                      onClose: () => setState(() => _link = null),
                    )
                  : parent == null
                  ? null
                  : _ThreadPane(
                      key: ValueKey('thread-${parent.id}'),
                      desk: desk,
                      parent: parent,
                      text: _reply,
                      onSend: () => _send(inThread: parent.id),
                      onPick: () => _pick(inThread: parent.id),
                      onDrop: (files) => _drop(files, inThread: parent.id),
                      onPasteClipboard: () =>
                          _pasteClipboard(inThread: parent.id),
                      attachments: _pending(inThread: parent.id),
                      onRemove: (index) =>
                          _removePending(index, inThread: parent.id),
                    );

              if (width < 760) {
                final Widget pane = room == null
                    ? sidebar
                    : thread ?? conversation;
                return ColoredBox(color: AlphaColors.black, child: pane);
              }
              final side = width >= 1100 ? 270.0 : 240.0;
              final threeUp = width >= 1180;
              return ColoredBox(
                color: AlphaColors.black,
                child: Row(
                  children: [
                    SizedBox(width: side, child: sidebar),
                    const VerticalDivider(width: 1, color: AlphaColors.line),
                    if (thread != null && !threeUp)
                      Expanded(child: thread)
                    else
                      Expanded(child: conversation),
                    if (thread != null && threeUp) ...[
                      const VerticalDivider(width: 1, color: AlphaColors.line),
                      SizedBox(width: 380, child: thread),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatefulWidget {
  const _Sidebar({
    required this.desk,
    required this.onNewDirect,
    required this.onNewChannel,
    this.onViewChats,
  });

  final ChatDirectory desk;
  final VoidCallback? onNewDirect;
  final VoidCallback? onNewChannel;
  final VoidCallback? onViewChats;

  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  String _query = '';
  bool _channelsOpen = true;
  bool _directsOpen = true;

  @override
  Widget build(BuildContext context) {
    final desk = widget.desk;
    final query = _query.trim().toLowerCase();
    bool shown(ChatRoom room) =>
        query.isEmpty || room.name.toLowerCase().contains(query);
    final channels = desk.channels.where(shown).toList();
    final filtered = desk.readOnly && desk.dates != null && query.isEmpty;
    String? dated(String none) => !filtered
        ? null
        : desk.searchingDates
        ? 'Loading…'
        : none;
    final directs = desk.directs.where(shown).toList();
    return ColoredBox(
      color: AlphaColors.black,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 8, desk.readOnly ? 18 : 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'The Alpha Agency',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AlphaType.body(17, weight: FontWeight.w800),
                  ),
                ),
                if (widget.onNewDirect != null)
                  IconButton(
                    tooltip: 'New message',
                    onPressed: widget.onNewDirect,
                    icon: const Icon(
                      Icons.edit_square,
                      size: 19,
                      color: AlphaColors.white,
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SizedBox(
              height: 36,
              child: TextField(
                style: AlphaType.body(13),
                decoration: InputDecoration(
                  hintText: 'Jump to…',
                  hintStyle: AlphaType.body(13, color: AlphaColors.mute),
                  prefixIcon: const Icon(
                    Icons.search,
                    size: 16,
                    color: AlphaColors.mute,
                  ),
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                  filled: true,
                  fillColor: AlphaColors.ink,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: AlphaColors.line),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: AlphaColors.line),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: AlphaColors.mist),
                  ),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
          ),
          if (widget.onViewChats != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: widget.onViewChats,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AlphaColors.white,
                    side: const BorderSide(color: AlphaColors.line),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: const Icon(Icons.visibility_outlined, size: 17),
                  label: Text(
                    'View chats',
                    style: AlphaType.body(13, weight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          const Divider(height: 1, color: AlphaColors.line),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 16),
              children: [
                if (desk.readOnly && desk.opened == null && desk.error != null)
                  _Hint(desk.error!),
                if (desk.searchFailed)
                  TextButton(
                    onPressed: () => desk.filterDates(desk.dates),
                    child: Text(
                      'Some chats could not be checked. Try again',
                      style: AlphaType.body(13, color: AlphaColors.warning),
                    ),
                  ),
                _SectionHeader(
                  label: 'Channels',
                  open: _channelsOpen,
                  onToggle: () =>
                      setState(() => _channelsOpen = !_channelsOpen),
                  onAdd: widget.onNewChannel,
                  addTip: 'Create a channel',
                ),
                if (_channelsOpen) ...[
                  for (final room in channels)
                    _RoomTile(
                      room: room,
                      selected: room.id == desk.openId,
                      unread: desk.isUnread(room),
                      inThread: desk.unreadInThread(room),
                      onTap: () => desk.openRoom(room),
                    ),
                  if (channels.isEmpty)
                    _Hint(
                      dated('No channel messages on these dates.') ??
                          (desk.ready ? 'No channels match.' : 'Loading…'),
                    ),
                ],
                const SizedBox(height: 14),
                _SectionHeader(
                  label: 'Direct messages',
                  open: _directsOpen,
                  onToggle: () => setState(() => _directsOpen = !_directsOpen),
                  onAdd: widget.onNewDirect,
                  addTip: 'Message someone',
                ),
                if (_directsOpen) ...[
                  for (final room in directs)
                    _RoomTile(
                      room: room,
                      selected: room.id == desk.openId,
                      unread: desk.isUnread(room),
                      inThread: desk.unreadInThread(room),
                      online:
                          !isNotesRoomId(room.id) &&
                          desk.online.contains(room.peerId),
                      onTap: () => desk.openRoom(room),
                    ),
                  if (directs.isEmpty)
                    _Hint(
                      dated('No direct messages on these dates.') ??
                          (query.isNotEmpty
                              ? 'Nobody matches.'
                              : !desk.readOnly
                              ? 'Start a conversation with the pencil.'
                              : desk.ready
                              ? 'No direct messages yet.'
                              : 'Loading…'),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Text(text, style: AlphaType.body(13, color: AlphaColors.mute)),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.label,
    required this.open,
    required this.onToggle,
    required this.onAdd,
    required this.addTip,
  });

  final String label;
  final bool open;
  final VoidCallback onToggle;
  final VoidCallback? onAdd;
  final String addTip;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(
                children: [
                  Icon(
                    open ? Icons.arrow_drop_down : Icons.arrow_right,
                    size: 20,
                    color: AlphaColors.mist,
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(
                        14,
                        color: AlphaColors.mist,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (onAdd != null)
          IconButton(
            tooltip: addTip,
            onPressed: onAdd,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add, size: 18, color: AlphaColors.mist),
          ),
      ],
    );
  }
}

class _RoomTile extends StatelessWidget {
  const _RoomTile({
    required this.room,
    required this.selected,
    required this.unread,
    required this.onTap,
    this.inThread = false,
    this.online,
  });

  final ChatRoom room;
  final bool selected;
  final bool unread;

  /// The unread message is a thread reply.
  final bool inThread;
  final bool? online;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = unread || selected ? AlphaColors.white : AlphaColors.mist;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? AlphaColors.ink : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              children: [
                if (room.isPrivate)
                  SizedBox(
                    width: 22,
                    child: Icon(Icons.lock_outline, size: 15, color: color),
                  )
                else if (room.isChannel)
                  SizedBox(
                    width: 22,
                    child: Text(
                      '#',
                      style: AlphaType.body(
                        16,
                        color: color,
                        weight: FontWeight.w700,
                      ),
                    ),
                  )
                else ...[
                  ChatAvatar(
                    name: room.name,
                    employeeId: room.peerId,
                    size: 20,
                    online: online,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    room.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AlphaType.body(
                      14,
                      color: color,
                      weight: unread || selected
                          ? FontWeight.w800
                          : FontWeight.w500,
                    ),
                  ),
                ),
                if (unread && !selected && inThread) ...[
                  Tooltip(
                    message: 'New reply in a thread',
                    child: Icon(Icons.forum_outlined, size: 14, color: color),
                  ),
                  const SizedBox(width: 6),
                ],
                if (unread && !selected)
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AlphaColors.white,
                      shape: BoxShape.circle,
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

class _Welcome extends StatelessWidget {
  const _Welcome({required this.desk});

  final ChatDirectory desk;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Chat', style: AlphaType.display(52)),
            const SizedBox(height: 10),
            Text(
              desk.searchingDates
                  ? 'Finding chats on these dates…'
                  : desk.dates != null &&
                        desk.channels.isEmpty &&
                        desk.directs.isEmpty
                  ? 'No chats on these dates.'
                  : 'Pick a channel or a person on the left.',
              textAlign: TextAlign.center,
              style: AlphaType.body(15, color: AlphaColors.mist),
            ),
          ],
        ),
      ),
    );
  }
}

/// A file drop zone with the "Drop to attach" cover.
class _DropZone extends StatefulWidget {
  const _DropZone({
    required this.label,
    required this.onDrop,
    required this.child,
  });

  final String label;

  /// Null turns dropping off.
  final Future<void> Function(List<DropItem> files)? onDrop;
  final Widget child;

  @override
  State<_DropZone> createState() => _DropZoneState();
}

class _DropZoneState extends State<_DropZone> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    final onDrop = widget.onDrop;
    final desktop =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows;
    if (onDrop == null || !desktop) return widget.child;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (detail) {
        setState(() => _over = false);
        onDrop(detail.files);
      },
      child: Stack(
        children: [
          widget.child,
          if (_over)
            Positioned.fill(
              child: Container(
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xE6000000),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AlphaColors.white, width: 2),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.upload_file,
                        size: 40,
                        color: AlphaColors.white,
                      ),
                      const SizedBox(height: 12),
                      Text(widget.label, style: AlphaType.display(34)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Conversation extends StatelessWidget {
  const _Conversation({
    super.key,
    required this.desk,
    required this.room,
    required this.text,
    required this.showBack,
    required this.onMembers,
    required this.onSend,
    required this.onPick,
    required this.onDrop,
    required this.onPasteClipboard,
    required this.attachments,
    required this.onRemove,
  });

  final ChatDirectory desk;
  final ChatRoom room;
  final TextEditingController text;
  final bool showBack;
  final VoidCallback onMembers;
  final VoidCallback onSend;
  final VoidCallback onPick;
  final Future<void> Function(List<DropItem> files) onDrop;
  final Future<bool> Function() onPasteClipboard;
  final List<ChatAttachment> attachments;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    final messages = desk.shownTop;
    final notes = isNotesRoomId(room.id);
    final online = !notes && desk.online.contains(room.peerId);
    return _DropZone(
      label: 'Drop to attach to ${room.title}',
      onDrop: desk.readOnly ? null : onDrop,
      child: Column(
        children: [
          Container(
            height: 60,
            padding: EdgeInsets.fromLTRB(showBack ? 4 : 20, 0, 12, 0),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AlphaColors.line)),
            ),
            child: Row(
              children: [
                if (showBack)
                  IconButton(
                    onPressed: desk.closeRoom,
                    icon: const Icon(
                      Icons.arrow_back,
                      color: AlphaColors.white,
                    ),
                  ),
                if (!room.isChannel) ...[
                  ChatAvatar(
                    name: room.name,
                    employeeId: room.peerId,
                    size: 28,
                    online: online,
                  ),
                  const SizedBox(width: 10),
                ] else if (room.isPrivate) ...[
                  const Icon(
                    Icons.lock_outline,
                    size: 18,
                    color: AlphaColors.white,
                  ),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        room.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(17, weight: FontWeight.w800),
                      ),
                      if (room.isChannel && room.topic.isNotEmpty)
                        Text(
                          room.topic,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AlphaType.body(12, color: AlphaColors.mute),
                        )
                      else if (!room.isChannel)
                        Text(
                          notes
                              ? 'Only you'
                              : online
                              ? 'Active'
                              : 'Away',
                          style: AlphaType.body(
                            12,
                            color: online
                                ? AlphaColors.online
                                : AlphaColors.mute,
                          ),
                        ),
                    ],
                  ),
                ),
                if (room.isPrivate) ...[
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: onMembers,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AlphaColors.white,
                      side: const BorderSide(color: AlphaColors.line),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    icon: const Icon(Icons.group_outlined, size: 18),
                    label: Text(
                      '${desk.members.length}',
                      style: AlphaType.mark(13),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (note) {
                if (desk.readOnly) return false;
                final metrics = note.metrics;
                if (metrics.pixels >= metrics.maxScrollExtent - 240) {
                  desk.loadOlder();
                }
                return false;
              },
              child: desk.readOnly && messages.isEmpty
                  ? ChatPageStatus(desk: desk)
                  : ListView.builder(
                      key: desk.readOnly
                          ? ValueKey((desk.dates, desk.pager?.index))
                          : null,
                      reverse: true,
                      padding: const EdgeInsets.only(top: 8, bottom: 8),
                      itemCount: messages.length + 1,
                      itemBuilder: (context, index) {
                        if (index == messages.length) {
                          if (desk.readOnly &&
                              (desk.dates != null ||
                                  (desk.pager?.hasOlder ?? false))) {
                            return const SizedBox(height: 8);
                          }
                          return _HistoryHead(
                            room: room,
                            loading: desk.loadingOlder,
                            hasOlder: desk.log.hasOlder,
                            owner: desk.readOnly ? desk.meName : null,
                          );
                        }
                        final at = messages.length - 1 - index;
                        final message = messages[at];
                        final previous = at > 0 ? messages[at - 1] : null;
                        return _Entry(
                          message: message,
                          previous: previous,
                          desk: desk,
                          onThread: () => desk.openThread(message),
                        );
                      },
                    ),
            ),
          ),
          if (desk.error != null) _ErrorLine(text: desk.error!),
          if (desk.readOnly) ChatPageBar(desk: desk),
          if (!desk.readOnly)
            ChatComposer(
              controller: text,
              hint: 'Message ${room.title}',
              sending: desk.sending,
              onSend: onSend,
              onPick: onPick,
              onPasteClipboard: onPasteClipboard,
              attachments: attachments,
              onRemove: onRemove,
              onQuality: (index, quality) {
                if (index < 0 || index >= attachments.length) return;
                attachments[index].quality = quality;
                desk.refreshUploads();
              },
              uploads: [
                for (final upload in desk.uploads)
                  if (upload.roomId == room.id && upload.inThread.isEmpty)
                    upload,
              ],
            ),
        ],
      ),
    );
  }
}

/// One message with its day line and grouping worked out from the one before.
class _Entry extends StatelessWidget {
  const _Entry({
    required this.message,
    required this.previous,
    required this.desk,
    this.onThread,
  });

  final ChatMessage message;
  final ChatMessage? previous;
  final ChatDirectory desk;
  final VoidCallback? onThread;

  @override
  Widget build(BuildContext context) {
    final day = DateTime.fromMillisecondsSinceEpoch(message.at);
    final before = previous;
    final newDay =
        before == null ||
        !isSameDay(DateTime.fromMillisecondsSinceEpoch(before.at), day);
    final grouped =
        !newDay &&
        !before.starred &&
        !message.starred &&
        before.senderId == message.senderId &&
        !before.removed &&
        !message.removed &&
        !before.system &&
        // A deleted message keeps its own header for the tag.
        !desk.showsDeleted(before) &&
        !desk.showsDeleted(message) &&
        message.at - before.at < _groupGap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (newDay && message.at > 0) DayDivider(day: dateOnly(day)),
        if (message.system)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Text(
              message.text,
              textAlign: TextAlign.center,
              style: AlphaType.body(12, color: AlphaColors.mute),
            ),
          )
        else if (message.starred)
          StarredNote(
            key: ValueKey(message.id),
            message: message,
            onUnstar: desk.readOnly ? null : () => desk.unstarNote(message),
            onDelete: desk.readOnly
                ? null
                : () => _confirmDelete(context, message),
          )
        else
          MessageRow(
            key: ValueKey(message.id),
            message: message,
            me: desk.me,
            grouped: grouped,
            onReact: (emoji) => desk.react(message, emoji),
            onDelete: () => _confirmDelete(context, message),
            onEdit: (text) => desk.edit(message, text),
            onForward: desk.readOnly || isNotesRoomId(message.roomId)
                ? null
                : () => _forward(context, message),
            onStar: desk.readOnly || isNotesRoomId(message.roomId)
                ? null
                : () => desk.toggleStar(message),
            starred: desk.isStarred(message),
            notes: isNotesRoomId(message.roomId),
            onCheck: desk.readOnly || !isNotesRoomId(message.roomId)
                ? null
                : () => desk.toggleCheck(message),
            onThread: isNotesRoomId(message.roomId) ||
                    (desk.readOnly && message.replyCount == 0)
                ? null
                : onThread,
            readOnly: desk.readOnly,
            deletedTag: desk.showsDeleted(message),
            deletedNote: desk.deletedNote(message),
            newReplies: onThread != null && desk.hasNewReplies(message),
          ),
      ],
    );
  }

  Future<void> _forward(BuildContext context, ChatMessage message) async {
    final people = await OfficeDirectory.people() ?? const <OfficePerson>[];
    if (!context.mounted) return;
    final rooms = [...desk.channels, ...desk.directs];
    final target = await pickForwardTarget(
      context,
      rooms: rooms,
      people: people,
      me: desk.me,
      excludeRoomId: message.roomId,
    );
    if (target == null || !context.mounted) return;
    await desk.forward(message, target);
    if (!context.mounted) return;
    final failure = desk.error;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AlphaColors.ink,
        content: Text(
          failure ??
              'Forwarded to ${target.isChannel ? target.title : target.name}.',
          style: AlphaType.body(14),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, ChatMessage message) async {
    if (message.starred) {
      final remove = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AlphaColors.black,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AlphaColors.line),
          ),
          title: Text(
            'Delete note?',
            style: AlphaType.body(18, weight: FontWeight.w800),
          ),
          content: Text(
            'This removes the starred copy from My Notes.',
            style: AlphaType.body(14, color: AlphaColors.mist),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(
                'CANCEL',
                style: AlphaType.mark(
                  12,
                  color: AlphaColors.mist,
                  tracking: 1.2,
                ),
              ),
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
      if (remove == true) await desk.unstarNote(message);
      return;
    }
    final everyone = desk.canDeleteForEveryone(message);
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AlphaColors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AlphaColors.line),
        ),
        title: Text(
          'Delete message?',
          style: AlphaType.body(18, weight: FontWeight.w800),
        ),
        content: Text(
          everyone
              ? 'Delete it for yourself, or for everyone in this conversation.'
              : 'This removes the message from your view only. '
                    'Others will still see it.',
          style: AlphaType.body(14, color: AlphaColors.mist),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              'CANCEL',
              style: AlphaType.mark(12, color: AlphaColors.mist, tracking: 1.2),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('me'),
            child: Text(
              'DELETE FROM ME',
              style: AlphaType.mark(
                12,
                color: AlphaColors.warning,
                tracking: 1.2,
              ),
            ),
          ),
          if (everyone)
            TextButton(
              onPressed: () => Navigator.of(context).pop('everyone'),
              child: Text(
                'DELETE FROM EVERYONE',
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
    if (choice == 'me') await desk.deleteForMe(message);
    if (choice == 'everyone') await desk.deleteForEveryone(message);
  }
}

class _HistoryHead extends StatelessWidget {
  const _HistoryHead({
    required this.room,
    required this.loading,
    required this.hasOlder,
    this.owner,
  });

  /// Whose chats an admin is viewing.
  final String? owner;

  final ChatRoom room;
  final bool loading;
  final bool hasOlder;

  @override
  Widget build(BuildContext context) {
    if (hasOlder || loading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AlphaColors.mist,
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (room.isChannel)
            Text(
              room.isPrivate ? room.name : '# ${room.name}',
              style: AlphaType.body(26, weight: FontWeight.w800),
            )
          else
            Row(
              children: [
                ChatAvatar(
                  name: room.name,
                  employeeId: room.peerId,
                  size: 56,
                ),
                const SizedBox(width: 14),
                Flexible(
                  child: Text(
                    room.name,
                    style: AlphaType.body(24, weight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 8),
          Text(
            room.isPrivate
                ? 'This is the very beginning of the private ${room.name} channel. '
                      'Only members and admins can see it.'
                : room.isChannel
                ? 'This is the very beginning of the # ${room.name} channel.'
                : isNotesRoomId(room.id)
                ? 'This is the beginning of My Notes. Messages here are saved '
                      'on the server. Admins can review work chats.'
                : owner != null
                ? 'This is the very beginning of direct messages between '
                      '$owner and ${room.name}.'
                : 'This is the very beginning of your direct messages with ${room.name}. '
                      'Admins can review work chats.',
            style: AlphaType.body(14, color: AlphaColors.mist),
          ),
        ],
      ),
    );
  }
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          style: AlphaType.body(13, color: AlphaColors.warning),
        ),
      ),
    );
  }
}

class _ThreadPane extends StatelessWidget {
  const _ThreadPane({
    super.key,
    required this.desk,
    required this.parent,
    required this.text,
    required this.onSend,
    required this.onPick,
    required this.onDrop,
    required this.onPasteClipboard,
    required this.attachments,
    required this.onRemove,
  });

  final ChatDirectory desk;
  final ChatMessage parent;
  final TextEditingController text;
  final VoidCallback onSend;
  final VoidCallback onPick;
  final Future<void> Function(List<DropItem> files) onDrop;
  final Future<bool> Function() onPasteClipboard;
  final List<ChatAttachment> attachments;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    final replies = desk.shownThread(parent.id);
    final room = desk.opened;
    return _DropZone(
      label: 'Drop to attach to this reply',
      onDrop: desk.readOnly ? null : onDrop,
      child: ColoredBox(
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
                  Text(
                    'Thread',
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
                    tooltip: 'Close thread',
                    onPressed: desk.closeThread,
                    icon: const Icon(Icons.close, color: AlphaColors.white),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                reverse: true,
                padding: const EdgeInsets.only(top: 8, bottom: 8),
                itemCount: replies.length + 1,
                itemBuilder: (context, index) {
                  if (index == replies.length) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (desk.isShown(parent))
                          _Entry(message: parent, previous: null, desk: desk),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
                          child: Row(
                            children: [
                              Text(
                                replies.isEmpty
                                    ? 'No replies yet'
                                    : replies.length == 1
                                    ? '1 reply'
                                    : '${replies.length} replies',
                                style: AlphaType.body(
                                  12,
                                  color: AlphaColors.mute,
                                  weight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Divider(
                                  color: AlphaColors.line,
                                  height: 1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }
                  final at = replies.length - 1 - index;
                  return _Entry(
                    message: replies[at],
                    previous: at > 0 ? replies[at - 1] : null,
                    desk: desk,
                  );
                },
              ),
            ),
            if (desk.error != null) _ErrorLine(text: desk.error!),
            if (!desk.readOnly)
              ChatComposer(
                controller: text,
                hint: 'Reply…',
                sending: desk.sending,
                onSend: onSend,
                onPick: onPick,
                onPasteClipboard: onPasteClipboard,
                attachments: attachments,
                onRemove: onRemove,
                onQuality: (index, quality) {
                  if (index < 0 || index >= attachments.length) return;
                  attachments[index].quality = quality;
                  desk.refreshUploads();
                },
                uploads: [
                  for (final upload in desk.uploads)
                    if (upload.roomId == parent.roomId &&
                        upload.inThread == parent.id)
                      upload,
                ],
              ),
          ],
        ),
      ),
    );
  }
}
