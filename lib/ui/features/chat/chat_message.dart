import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../data/api/gemini_api.dart';
import '../../../data/chat/chat_directory.dart';
import '../../../data/chat/chat_files.dart';
import '../../../data/chat/chat_link_preview.dart';
import '../../../data/chat/chat_media.dart';
import '../../../data/firestore/office_directory.dart';
import '../../../data/firestore/profile_photo.dart';
import '../../../domain/models/chat.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import '../../core/widgets/sheets.dart';
import '../../core/widgets/ai_markdown.dart';
import '../../core/widgets/enter_to_send.dart';
import '../../core/widgets/loading_dots.dart';
import 'chat_ai_pane.dart';
import 'chat_clipboard.dart';
import 'chat_media_viewer.dart';
import 'chat_dialogs.dart';
import 'chat_link_pane.dart';

bool get chatHasHover {
  final platform = defaultTargetPlatform;
  return platform == TargetPlatform.macOS ||
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux;
}

bool _isPhotoOrVideo(ChatMessage message) {
  if (!message.hasMedia) return false;
  final name = message.mediaName.isNotEmpty
      ? message.mediaName
      : Uri.tryParse(message.mediaUrl)?.path ?? '';
  return message.isImage ||
      name.toLowerCase().endsWith('.gif') ||
      ChatMedia.isImage(name) ||
      ChatMedia.isVideo(name);
}

/// A starred message in My Notes: who sent it, the date, and the message.
class StarredNote extends StatefulWidget {
  const StarredNote({
    super.key,
    required this.message,
    this.onUnstar,
    this.onDelete,
  });

  final ChatMessage message;
  final VoidCallback? onUnstar;
  final VoidCallback? onDelete;

  @override
  State<StarredNote> createState() => _StarredNoteState();
}

class _StarredNoteState extends State<StarredNote> {
  bool _hover = false;

  Future<void> _actions() async {
    if (widget.onUnstar == null && widget.onDelete == null) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AlphaColors.black,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheet) {
        void run(VoidCallback action) {
          Navigator.of(sheet).pop();
          action();
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.onUnstar != null)
                  _SheetAction(
                    icon: Icons.star,
                    label: 'Unstar',
                    onTap: () => run(widget.onUnstar!),
                  ),
                if (widget.onDelete != null)
                  _SheetAction(
                    icon: Icons.delete_outline,
                    label: 'Delete',
                    danger: true,
                    onTap: () => run(widget.onDelete!),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final when = DateTime.fromMillisecondsSinceEpoch(
      message.starAt > 0 ? message.starAt : message.at,
    );
    final who = message.starFromName.trim().isEmpty
        ? message.senderName
        : message.starFromName.trim();
    final showTools =
        chatHasHover &&
        _hover &&
        (widget.onUnstar != null || widget.onDelete != null);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onLongPress: chatHasHover ? null : _actions,
        child: Stack(
          children: [
            AnimatedContainer(
              duration: AlphaMotion.press,
              color: _hover && chatHasHover
                  ? AlphaColors.panel
                  : Colors.transparent,
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    who.isEmpty ? 'Someone' : who,
                    style: AlphaType.body(15, weight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    message.starAt == 0 && message.at == 0
                        ? ''
                        : '${formatDay(when)}  ·  ${formatHm(when)}',
                    style: AlphaType.body(12, color: AlphaColors.mute),
                  ),
                  if (message.starBody.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      message.starBody,
                      style: AlphaType.body(15, height: 1.45),
                    ),
                  ],
                ],
              ),
            ),
            if (showTools)
              Positioned(
                top: 2,
                right: 16,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AlphaColors.black,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AlphaColors.line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onUnstar != null)
                        _ToolButton(
                          tip: 'Unstar',
                          onTap: widget.onUnstar!,
                          child: const Icon(
                            Icons.star,
                            size: 17,
                            color: AlphaColors.mist,
                          ),
                        ),
                      if (widget.onDelete != null)
                        _ToolButton(
                          tip: 'Delete',
                          onTap: widget.onDelete!,
                          child: const Icon(
                            Icons.delete_outline,
                            size: 17,
                            color: AlphaColors.warning,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class ChatAvatar extends StatelessWidget {
  const ChatAvatar({
    super.key,
    required this.name,
    this.size = 36,
    this.online,
    this.employeeId = '',
    this.light = false,
  });

  final String name;
  final double size;

  /// Used to show this person's uploaded display picture.
  final String employeeId;

  /// Initials drawn for a white chip, such as the signed-in rail.
  final bool light;

  /// Null hides the presence dot.
  final bool? online;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: ProfilePhoto.changes,
      builder: (context, _, _) {
        final photo = ProfilePhoto.of(employeeId);
        return _face(photo);
      },
    );
  }

  Widget _face(String photo) {
    final letters = initialsOf(name);
    final radius = BorderRadius.circular(size * 0.24);
    final face = ClipRRect(
      borderRadius: radius,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: light ? AlphaColors.white : AlphaColors.panel,
          borderRadius: radius,
          border: Border.all(color: AlphaColors.line),
        ),
        child: photo.isEmpty
            ? Text(
                letters.isEmpty ? '?' : letters,
                style: AlphaType.mark(
                  size * 0.34,
                  color: light ? AlphaColors.black : AlphaColors.mist,
                  tracking: 0,
                ),
              )
            : Image.network(
                photo,
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) => Text(
                  letters.isEmpty ? '?' : letters,
                  style: AlphaType.mark(
                    size * 0.34,
                    color: light ? AlphaColors.black : AlphaColors.mist,
                    tracking: 0,
                  ),
                ),
              ),
      ),
    );
    final dot = online;
    if (dot == null) return face;
    final dotSize = (size * 0.38).clamp(10.0, 14.0);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          face,
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: dotSize,
              height: dotSize,
              decoration: BoxDecoration(
                color: dot ? AlphaColors.online : AlphaColors.black,
                shape: BoxShape.circle,
                border: Border.all(color: AlphaColors.black, width: 2),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DayDivider extends StatelessWidget {
  const DayDivider({super.key, required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final today = dateOnly(DateTime.now());
    final label = isSameDay(day, today)
        ? 'Today'
        : isSameDay(day, today.subtract(const Duration(days: 1)))
        ? 'Yesterday'
        : formatDay(day);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          const Expanded(child: Divider(color: AlphaColors.line, height: 1)),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: AlphaColors.black,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AlphaColors.line),
            ),
            child: Text(
              label,
              style: AlphaType.body(
                12,
                color: AlphaColors.mist,
                weight: FontWeight.w700,
              ),
            ),
          ),
          const Expanded(child: Divider(color: AlphaColors.line, height: 1)),
        ],
      ),
    );
  }
}

class MessageRow extends StatefulWidget {
  const MessageRow({
    super.key,
    required this.message,
    required this.me,
    required this.grouped,
    required this.onReact,
    required this.onDelete,
    required this.onEdit,
    this.onForward,
    this.onThread,
    this.onStar,
    this.starred = false,
    this.notes = false,
    this.onCheck,
    this.newReplies = false,
    this.readOnly = false,
    this.deletedTag = false,
    this.deletedNote,
  });

  final ChatMessage message;
  final String me;

  /// Follows a message from the same person, so name and face are hidden.
  final bool grouped;
  final ValueChanged<String> onReact;
  final VoidCallback onDelete;
  final ValueChanged<String> onEdit;
  final VoidCallback? onForward;

  /// Saves this message into My Notes, or removes that saved copy.
  final VoidCallback? onStar;

  /// True when this person has already starred the message.
  final bool starred;

  /// My Notes uses check, edit, and delete instead of chat actions.
  final bool notes;

  /// Marks a note in My Notes done, or clears that mark.
  final VoidCallback? onCheck;

  /// Null inside a thread, where replies cannot open another thread.
  final VoidCallback? onThread;

  /// The thread got replies this person has not opened yet.
  final bool newReplies;

  /// Hides every action that would change the conversation.
  final bool readOnly;

  /// Shows a deleted message's content with a tag. Used by viewers.
  final bool deletedTag;

  /// Replaces the content of a message deleted for everyone.
  final String? deletedNote;

  @override
  State<MessageRow> createState() => _MessageRowState();
}

class _MessageRowState extends State<MessageRow> {
  bool _hover = false;
  TextEditingController? _editing;
  Map<String, String> _names = const {};

  bool get _mine => widget.message.senderId == widget.me;

  ChatMessage get _shown => widget.deletedTag && widget.message.deleted
      ? widget.message.revealed()
      : widget.message;

  @override
  void initState() {
    super.initState();
    _loadTaggable().then((people) {
      if (!mounted) return;
      setState(() {
        _names = {
          for (final person in people) chatKey(person.employeeId): person.name,
        };
      });
    });
  }

  @override
  void dispose() {
    _editing?.dispose();
    super.dispose();
  }

  void _startEdit() {
    setState(() {
      _editing = TextEditingController(text: widget.message.text);
    });
  }

  void _stopEdit() {
    final editing = _editing;
    setState(() => _editing = null);
    editing?.dispose();
  }

  void _saveEdit() {
    final text = _editing?.text ?? '';
    _stopEdit();
    widget.onEdit(text);
  }

  Future<void> _addReaction() async {
    final emoji = await pickEmoji(context);
    if (emoji != null) widget.onReact(emoji);
  }

  void _openAi() {
    ChatAiScope.maybeOf(context)?.open(widget.message);
  }

  Future<void> _actions() async {
    final message = _shown;
    if (message.deleted || widget.deletedNote != null) return;
    final canAct = !widget.readOnly;
    // The AI helper keeps notes under the owner's id.
    final ai = canAct ? ChatAiScope.maybeOf(context) : null;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AlphaColors.black,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheet) {
        void run(VoidCallback action) {
          Navigator.of(sheet).pop();
          action();
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.notes) ...[
                  if (canAct && widget.onCheck != null)
                    _SheetAction(
                      icon: message.checked
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      label: message.checked ? 'Uncheck' : 'Check',
                      onTap: () => run(widget.onCheck!),
                    ),
                  if (canAct && _mine && message.text.isNotEmpty)
                    _SheetAction(
                      icon: Icons.edit_outlined,
                      label: 'Edit',
                      onTap: () => run(_startEdit),
                    ),
                  if (canAct)
                    _SheetAction(
                      icon: Icons.delete_outline,
                      label: 'Delete',
                      danger: true,
                      onTap: () => run(widget.onDelete),
                    ),
                ] else ...[
                  if (canAct) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final emoji in chatEmoji.take(6))
                          InkWell(
                            onTap: () => run(() => widget.onReact(emoji)),
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                emoji,
                                style: const TextStyle(fontSize: 26),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _SheetAction(
                      icon: Icons.add_reaction_outlined,
                      label: 'Add reaction',
                      onTap: () => run(_addReaction),
                    ),
                  ],
                  if (widget.onThread != null)
                    _SheetAction(
                      icon: Icons.forum_outlined,
                      label: 'Reply in thread',
                      onTap: () => run(widget.onThread!),
                    ),
                  if (canAct && widget.onStar != null && !message.starred)
                    _SheetAction(
                      icon: widget.starred ? Icons.star : Icons.star_border,
                      label: widget.starred ? 'Unstar' : 'Star',
                      onTap: () => run(widget.onStar!),
                    ),
                  if (widget.onForward != null &&
                      (message.text.isNotEmpty || message.hasMedia))
                    _SheetAction(
                      icon: Icons.shortcut,
                      label: 'Forward',
                      onTap: () => run(widget.onForward!),
                    ),
                  if (ai != null &&
                      !message.system &&
                      chatHasHover &&
                      !_isPhotoOrVideo(message))
                    _SheetAction(
                      icon: Icons.auto_awesome_outlined,
                      label: 'AI helper',
                      onTap: () => run(_openAi),
                    ),
                  if (message.hasMedia) ...[
                    _SheetAction(
                      icon: Icons.open_in_new,
                      label: 'Open',
                      onTap: () => run(() => openChatMedia(context, message)),
                    ),
                    _SheetAction(
                      icon: Icons.download_outlined,
                      label: 'Download',
                      onTap: () =>
                          run(() => downloadChatMedia(context, message)),
                    ),
                    if (chatDesktopClipboard && chatMediaIsImage(message))
                      _SheetAction(
                        icon: Icons.copy,
                        label: 'Copy image',
                        onTap: () => run(() => copyChatImage(context, message)),
                      ),
                  ],
                  if (message.text.isNotEmpty)
                    _SheetAction(
                      icon: Icons.copy,
                      label: 'Copy text',
                      onTap: () => run(() {
                        Clipboard.setData(ClipboardData(text: message.text));
                      }),
                    ),
                  if (canAct && _mine && message.text.isNotEmpty)
                    _SheetAction(
                      icon: Icons.edit_outlined,
                      label: 'Edit message',
                      onTap: () => run(_startEdit),
                    ),
                  if (canAct)
                    _SheetAction(
                      icon: Icons.delete_outline,
                      label: 'Delete message',
                      danger: true,
                      onTap: () => run(widget.onDelete),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final message = _shown;
    final when = DateTime.fromMillisecondsSinceEpoch(message.at);
    final showTools =
        chatHasHover &&
        _hover &&
        !message.deleted &&
        widget.deletedNote == null &&
        _editing == null &&
        (!widget.readOnly || message.hasMedia || widget.onThread != null);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.grouped)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  child: Text(
                    message.senderName.isEmpty
                        ? message.senderId
                        : message.senderName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AlphaType.body(15, weight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  message.at == 0 ? '' : formatHm(when),
                  style: AlphaType.body(12, color: AlphaColors.mute),
                ),
                if (widget.starred) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.star, size: 14, color: AlphaColors.white),
                ],
                if (widget.notes && message.checked) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.check, size: 14, color: AlphaColors.white),
                ],
                if (widget.deletedTag) ...[
                  const SizedBox(width: 8),
                  const _DeletedTag(),
                ],
              ],
            ),
          ),
        if (_editing != null)
          _EditBox(
            controller: _editing!,
            onSave: _saveEdit,
            onCancel: _stopEdit,
          )
        else if (widget.deletedNote != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.block, size: 15, color: AlphaColors.mute),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  widget.deletedNote!,
                  style: AlphaType.body(
                    14,
                    color: AlphaColors.mute,
                    height: 1.5,
                  ).copyWith(fontStyle: FontStyle.italic),
                ),
              ),
            ],
          )
        else if (widget.deletedTag)
          Opacity(opacity: 0.6, child: _Content(message: message))
        else
          _Content(message: message),
        if (!widget.notes &&
            message.reactions.isNotEmpty &&
            !message.deleted &&
            widget.deletedNote == null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final entry in message.reactions.entries)
                  _ReactionChip(
                    emoji: entry.key,
                    count: entry.value.length,
                    mine: entry.value.contains(widget.me),
                    who: reactionWho(
                      entry.value,
                      me: widget.me,
                      names: _names,
                    ),
                    onTap: widget.readOnly
                        ? null
                        : () => widget.onReact(entry.key),
                  ),
                if (!widget.readOnly)
                  _ReactionChip(
                    icon: Icons.add_reaction_outlined,
                    onTap: _addReaction,
                  ),
              ],
            ),
          ),
        if (widget.onThread != null && message.replyCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: InkWell(
              onTap: widget.onThread,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: widget.newReplies ? 10 : 4,
                  vertical: 4,
                ),
                decoration: widget.newReplies
                    ? BoxDecoration(
                        color: AlphaColors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AlphaColors.white),
                      )
                    : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.newReplies) ...[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: AlphaColors.white,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      message.replyCount == 1
                          ? '1 reply'
                          : '${message.replyCount} replies',
                      style: AlphaType.body(13, weight: FontWeight.w800),
                    ),
                    if (message.lastReplyAt > 0) ...[
                      const SizedBox(width: 8),
                      Text(
                        'Last reply ${formatHm(DateTime.fromMillisecondsSinceEpoch(message.lastReplyAt))}',
                        style: AlphaType.body(12, color: AlphaColors.mute),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onLongPress: chatHasHover ? null : _actions,
        child: Stack(
          children: [
            AnimatedContainer(
              duration: AlphaMotion.press,
              color: widget.deletedTag
                  ? _deletedRed.withValues(alpha: _hover ? 0.1 : 0.06)
                  : _hover && chatHasHover
                  ? AlphaColors.panel
                  : Colors.transparent,
              padding: EdgeInsets.fromLTRB(
                20,
                widget.grouped ? 2 : 10,
                20,
                widget.deletedTag ? 10 : 2,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 36,
                    child: widget.grouped
                        ? (_hover && chatHasHover && message.at > 0
                              ? Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    formatHm(when).split(' ').first,
                                    style: AlphaType.body(
                                      10,
                                      color: AlphaColors.mute,
                                    ),
                                  ),
                                )
                              : null)
                        : ChatAvatar(
                            name: message.senderName.isEmpty
                                ? message.senderId
                                : message.senderName,
                            employeeId: message.senderId,
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: body),
                ],
              ),
            ),
            if (widget.deletedTag)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 3,
                child: ColoredBox(color: _deletedRed.withValues(alpha: 0.7)),
              ),
            if (showTools)
              Positioned(
                top: 2,
                right: 16,
                child: _Toolbar(
                  readOnly: widget.readOnly,
                  mine: _mine,
                  notes: widget.notes,
                  checked: message.checked,
                  onCheck: widget.readOnly ? null : widget.onCheck,
                  canEdit: _mine && message.text.isNotEmpty,
                  canForward:
                      widget.onForward != null &&
                      (message.text.isNotEmpty || message.hasMedia),
                  onReact: widget.onReact,
                  onAddReaction: _addReaction,
                  onThread: widget.onThread,
                  onForward: widget.onForward,
                  onStar: widget.readOnly ? null : widget.onStar,
                  starred: widget.starred,
                  onOpen: widget.notes || !message.hasMedia
                      ? null
                      : () => openChatMedia(context, message),
                  onDownload: widget.notes || !message.hasMedia
                      ? null
                      : () => downloadChatMedia(context, message),
                  onAi:
                      widget.notes ||
                          widget.readOnly ||
                          ChatAiScope.maybeOf(context) == null ||
                          message.system ||
                          !chatHasHover ||
                          _isPhotoOrVideo(message)
                      ? null
                      : _openAi,
                  onEdit: _startEdit,
                  onDelete: widget.onDelete,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EditedTag extends StatelessWidget {
  const _EditedTag();

  static const _color = Color(0xFFFFC857);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: _color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.edit, size: 11, color: _color),
          const SizedBox(width: 4),
          Text(
            'Edited',
            style: AlphaType.body(11, color: _color, weight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

const _deletedRed = Color(0xFFFF6B6B);

class _DeletedTag extends StatelessWidget {
  const _DeletedTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: _deletedRed.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        'Deleted',
        style: AlphaType.body(11, color: _deletedRed, weight: FontWeight.w700),
      ),
    );
  }
}

class _Content extends StatelessWidget {
  const _Content({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    if (message.deleted) {
      return Text(
        'This message was deleted.',
        style: AlphaType.body(15, color: AlphaColors.mute),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (message.isImage)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: GestureDetector(
              onTap: () => openChatMedia(context, message),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 360,
                    maxHeight: 260,
                  ),
                  child: _StoredImage(message: message),
                ),
              ),
            ),
          )
        else if (message.hasMedia)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: _FileCard(message: message),
          ),
        if (message.hasMedia) _MediaActions(message: message),
        if (message.text.isNotEmpty)
          _LinkText(text: message.text, edited: message.edited),
        for (final link in chatLinksIn(message.text).take(3))
          ChatLinkPreviewCard(url: link),
      ],
    );
  }
}

/// Message text with web addresses underlined and opened in the browser.
class _LinkText extends StatefulWidget {
  const _LinkText({required this.text, required this.edited});

  final String text;
  final bool edited;

  @override
  State<_LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<_LinkText> {
  final List<TapGestureRecognizer> _taps = [];

  @override
  void dispose() {
    _clearTaps();
    super.dispose();
  }

  void _clearTaps() {
    for (final tap in _taps) {
      tap.dispose();
    }
    _taps.clear();
  }

  Future<void> _open(String raw) => openChatLink(context, raw);

  List<InlineSpan> _spans() {
    _clearTaps();
    // Preserve Shift+Enter breaks the same way for every reader.
    final text = widget.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final spans = <InlineSpan>[];
    var from = 0;
    for (final match in chatLinkPattern.allMatches(text)) {
      var link = match.group(0)!;
      // Sentence punctuation right after an address belongs to the sentence.
      final trailing = RegExp(r'[.,;:!?)\]]+$').firstMatch(link);
      if (trailing != null) link = link.substring(0, trailing.start);
      if (link.isEmpty) continue;
      if (match.start > from) {
        spans.add(TextSpan(text: text.substring(from, match.start)));
      }
      final tap = TapGestureRecognizer()..onTap = () => _open(link);
      _taps.add(tap);
      spans.add(
        TextSpan(
          text: link,
          recognizer: tap,
          mouseCursor: SystemMouseCursors.click,
          style: AlphaType.body(
            15,
            height: 1.45,
            weight: FontWeight.w700,
            color: AlphaColors.link,
          ).copyWith(
            decoration: TextDecoration.underline,
            decorationColor: AlphaColors.link,
          ),
        ),
      );
      from = match.start + link.length;
    }
    if (from < text.length) spans.add(TextSpan(text: text.substring(from)));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final span = TextSpan(
      children: [
        ..._spans(),
        // Sits right after the words that were changed.
        if (widget.edited)
          const WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(left: 8),
              child: _EditedTag(),
            ),
          ),
      ],
    );
    final style = AlphaType.body(15, height: 1.45);
    final rich = Text.rich(span, style: style, softWrap: true);
    if (chatDesktopClipboard) {
      // SelectionArea keeps copy, and lets a link use the click cursor.
      return SelectionArea(child: rich);
    }
    return rich;
  }
}

/// Opens a chat link in the side panel, or in the browser on a phone.
Future<void> openChatLink(BuildContext context, String raw) async {
  final address = normalizeChatLink(raw);
  if (address == null) return;
  final uri = Uri.tryParse(address);
  if (uri == null) return;
  final panel = ChatLinkScope.maybeOf(context);
  if (panel != null) {
    panel.open(address);
    return;
  }
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on Object catch (error) {
    debugPrint('Link was not opened: $error');
  }
}

/// Title, site, and image for a link in a chat message.
class ChatLinkPreviewCard extends StatefulWidget {
  const ChatLinkPreviewCard({super.key, required this.url});

  final String url;

  @override
  State<ChatLinkPreviewCard> createState() => _ChatLinkPreviewCardState();
}

class _ChatLinkPreviewCardState extends State<ChatLinkPreviewCard> {
  ChatLinkPreview? _preview;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ChatLinkPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _load();
  }

  Future<void> _load() async {
    final requested = widget.url;
    final preview = await ChatLinkPreviewDirectory.instance.load(requested);
    if (!mounted || widget.url != requested) return;
    setState(() => _preview = preview);
  }

  @override
  Widget build(BuildContext context) {
    final preview =
        _preview ??
        ChatLinkPreview(
          url: widget.url,
          host: Uri.tryParse(widget.url)?.host ?? widget.url,
        );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: AlphaColors.ink,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => openChatLink(context, preview.url),
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AlphaColors.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (preview.imageUrl.isNotEmpty)
                    ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(10),
                      ),
                      child: Image.network(
                        preview.imageUrl,
                        height: 140,
                        width: double.infinity,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stack) =>
                            const SizedBox.shrink(),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          preview.site,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AlphaType.body(11, color: AlphaColors.mute),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          preview.heading,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AlphaType.body(14, weight: FontWeight.w700),
                        ),
                        if (preview.description.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            preview.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AlphaType.body(
                              12,
                              color: AlphaColors.mist,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens images and videos inside the app. Other files open from the copy
/// saved on this device.
Future<void> openChatMedia(BuildContext context, ChatMessage message) async {
  if (chatMediaIsImage(message) || chatMediaIsVideo(message)) {
    await showChatMediaViewer(context, message);
    return;
  }
  try {
    final file = await ChatFiles.fetch(message, chatDatabaseUrl);
    if (file != null) {
      await launchUrl(Uri.file(file.path));
      return;
    }
    if (message.mediaUrl.isNotEmpty) {
      await launchUrl(
        Uri.parse(message.mediaUrl),
        mode: LaunchMode.externalApplication,
      );
    }
  } on Object catch (error) {
    debugPrint('Chat file was not opened: $error');
  }
}

/// Saves an attachment to a location the user chooses.
Future<void> downloadChatMedia(
  BuildContext context,
  ChatMessage message,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void tell(String text) {
    messenger?.showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  try {
    final file = await ChatFiles.fetch(message, chatDatabaseUrl);
    if (file == null) {
      tell('The file could not be downloaded.');
      return;
    }
    var name = message.mediaName.trim().replaceAll(
      RegExp(r'[\\/:*?"<>|]'),
      '_',
    );
    if (name.isEmpty) {
      final cached = file.uri.pathSegments.last;
      name = cached.isEmpty ? 'file' : cached;
    }
    final Uri? saved;
    if (FilePicker.supportsSaveFileFromStream) {
      saved = await FilePicker.saveFileFromStream(
        fileName: name,
        data: file.openRead().map(Uint8List.fromList),
        mimeType: ChatMedia.contentType(name),
        dialogTitle: 'Download $name',
      );
    } else {
      saved = await FilePicker.saveFile(
        fileName: name,
        bytes: await file.readAsBytes(),
        mimeType: ChatMedia.contentType(name),
        dialogTitle: 'Download $name',
      );
    }
    if (saved != null) tell('Downloaded $name');
  } on Object catch (error) {
    debugPrint('Chat file was not downloaded: $error');
    tell('The file could not be downloaded.');
  }
}

/// Copies a chat image onto the Windows or macOS clipboard.
Future<void> copyChatImage(BuildContext context, ChatMessage message) async {
  if (!chatDesktopClipboard || !chatMediaIsImage(message)) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  void tell(String text) {
    messenger?.showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  try {
    final file = await ChatFiles.fetch(message, chatDatabaseUrl);
    if (file == null) {
      tell('The image could not be copied.');
      return;
    }
    final copied = await writeChatClipboardImage(await file.readAsBytes());
    tell(copied ? 'Image copied' : 'The image could not be copied.');
  } on Object catch (error) {
    debugPrint('Chat image was not copied: $error');
    tell('The image could not be copied.');
  }
}

class _MediaActions extends StatelessWidget {
  const _MediaActions({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final style = TextButton.styleFrom(
      foregroundColor: AlphaColors.mist,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(0, 30),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton.icon(
            onPressed: () => openChatMedia(context, message),
            style: style,
            icon: const Icon(Icons.open_in_new, size: 15),
            label: Text(
              'Open',
              style: AlphaType.body(12, color: AlphaColors.mist),
            ),
          ),
          const SizedBox(width: 4),
          TextButton.icon(
            onPressed: () => downloadChatMedia(context, message),
            style: style,
            icon: const Icon(Icons.download_outlined, size: 16),
            label: Text(
              'Download',
              style: AlphaType.body(12, color: AlphaColors.mist),
            ),
          ),
          if (chatDesktopClipboard && chatMediaIsImage(message)) ...[
            const SizedBox(width: 4),
            TextButton.icon(
              onPressed: () => copyChatImage(context, message),
              style: style,
              icon: const Icon(Icons.copy, size: 15),
              label: Text(
                'Copy',
                style: AlphaType.body(12, color: AlphaColors.mist),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StoredImage extends StatefulWidget {
  const _StoredImage({required this.message});

  final ChatMessage message;

  @override
  State<_StoredImage> createState() => _StoredImageState();
}

class _StoredImageState extends State<_StoredImage> {
  late final _file = ChatFiles.fetch(widget.message, chatDatabaseUrl);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _file,
      builder: (context, snap) {
        final file = snap.data;
        if (file != null) {
          return Image.file(
            file,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stack) =>
                _FileCard(message: widget.message),
          );
        }
        if (snap.connectionState == ConnectionState.done) {
          return _FileCard(message: widget.message);
        }
        return Container(
          width: 240,
          height: 160,
          color: AlphaColors.panel,
          alignment: Alignment.center,
          child: const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AlphaColors.mist,
            ),
          ),
        );
      },
    );
  }
}

String _fileSize(int bytes) {
  if (bytes <= 0) return 'Open';
  if (bytes < 1024) return '$bytes B · Open';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB · Open';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB · Open';
}

class _FileCard extends StatelessWidget {
  const _FileCard({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.panel,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: () => openChatMedia(context, message),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AlphaColors.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AlphaColors.white,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.insert_drive_file_outlined,
                  size: 18,
                  color: AlphaColors.black,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message.mediaName.isEmpty ? 'File' : message.mediaName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(14, weight: FontWeight.w700),
                    ),
                    Text(
                      _fileSize(message.mediaSize),
                      style: AlphaType.body(12, color: AlphaColors.mute),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditBox extends StatelessWidget {
  const _EditBox({
    required this.controller,
    required this.onSave,
    required this.onCancel,
  });

  final TextEditingController controller;
  final VoidCallback onSave;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        EnterToSend(
          onSend: onSave,
          controller: controller,
          onEscape: onCancel,
          child: TextField(
            controller: controller,
            autofocus: true,
            minLines: 1,
            maxLines: 6,
            textInputAction: TextInputAction.newline,
            style: AlphaType.body(15),
            decoration: const InputDecoration(isDense: true),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: onCancel,
              child: Text(
                'CANCEL',
                style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1),
              ),
            ),
            const SizedBox(width: 4),
            FilledButton(
              onPressed: onSave,
              style: FilledButton.styleFrom(
                backgroundColor: AlphaColors.white,
                foregroundColor: AlphaColors.black,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(
                'SAVE',
                style: AlphaType.mark(
                  11,
                  color: AlphaColors.black,
                  tracking: 1,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Names of the people behind a reaction, for the hover label.
String reactionWho(
  Set<String> ids, {
  required String me,
  Map<String, String> names = const {},
}) {
  final labels = <String>[];
  var mine = false;
  for (final id in ids) {
    if (chatKey(id) == chatKey(me)) {
      mine = true;
      continue;
    }
    final name = names[chatKey(id)]?.trim() ?? '';
    labels.add(name.isEmpty ? id : name);
  }
  labels.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  if (mine) labels.add('You');
  return labels.join(', ');
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    this.emoji,
    this.count = 0,
    this.mine = false,
    this.icon,
    this.who = '',
    required this.onTap,
  });

  final String? emoji;
  final int count;
  final bool mine;
  final IconData? icon;
  final String who;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final chip = Material(
      color: mine ? AlphaColors.white : AlphaColors.panel,
      shape: StadiumBorder(
        side: BorderSide(color: mine ? AlphaColors.white : AlphaColors.line),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          child: icon != null
              ? Icon(icon, size: 16, color: AlphaColors.mist)
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(emoji!, style: const TextStyle(fontSize: 14)),
                    const SizedBox(width: 5),
                    Text(
                      '$count',
                      style: AlphaType.body(
                        12,
                        color: mine ? AlphaColors.black : AlphaColors.white,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
    if (who.isEmpty) return chip;
    return Tooltip(
      message: who,
      waitDuration: const Duration(milliseconds: 250),
      child: chip,
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    this.readOnly = false,
    required this.mine,
    required this.canEdit,
    required this.canForward,
    required this.onReact,
    required this.onAddReaction,
    required this.onThread,
    required this.onForward,
    this.onStar,
    this.starred = false,
    this.notes = false,
    this.checked = false,
    this.onCheck,
    this.onOpen,
    this.onDownload,
    required this.onAi,
    required this.onEdit,
    required this.onDelete,
  });

  final bool readOnly;
  final bool mine;
  final bool notes;
  final bool checked;
  final VoidCallback? onCheck;
  final bool canEdit;
  final bool canForward;
  final ValueChanged<String> onReact;
  final VoidCallback onAddReaction;
  final VoidCallback? onThread;
  final VoidCallback? onForward;
  final VoidCallback? onStar;
  final bool starred;
  final VoidCallback? onOpen;
  final VoidCallback? onDownload;
  final VoidCallback? onAi;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AlphaColors.black,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (notes && !readOnly && onCheck != null)
            _ToolButton(
              tip: checked ? 'Uncheck' : 'Check',
              onTap: onCheck!,
              child: Icon(
                checked ? Icons.check_box : Icons.check_box_outline_blank,
                size: 17,
                color: AlphaColors.mist,
              ),
            ),
          if (!notes && !readOnly)
            for (final emoji in quickReactions)
              _ToolButton(
                tip: 'React $emoji',
                onTap: () => onReact(emoji),
                child: Text(emoji, style: const TextStyle(fontSize: 15)),
              ),
          if (!notes && !readOnly)
            _ToolButton(
              tip: 'Add reaction',
              onTap: onAddReaction,
              child: const Icon(
                Icons.add_reaction_outlined,
                size: 17,
                color: AlphaColors.mist,
              ),
            ),
          if (!notes && onThread != null)
            _ToolButton(
              tip: readOnly ? 'Open thread' : 'Reply in thread',
              onTap: onThread!,
              child: const Icon(
                Icons.forum_outlined,
                size: 17,
                color: AlphaColors.mist,
              ),
            ),
          if (!notes && canForward && onForward != null)
            _ToolButton(
              tip: 'Forward',
              onTap: onForward!,
              child: const Icon(
                Icons.shortcut,
                size: 17,
                color: AlphaColors.mist,
              ),
            ),
          if (!notes && onStar != null)
            _ToolButton(
              tip: starred ? 'Unstar' : 'Star',
              onTap: onStar!,
              child: Icon(
                starred ? Icons.star : Icons.star_border,
                size: 17,
                color: AlphaColors.mist,
              ),
            ),
          if (onOpen != null)
            _ToolButton(
              tip: 'Open',
              onTap: onOpen!,
              child: const Icon(
                Icons.open_in_new,
                size: 17,
                color: AlphaColors.mist,
              ),
            ),
          if (onDownload != null)
            _ToolButton(
              tip: 'Download',
              onTap: onDownload!,
              child: const Icon(
                Icons.download_outlined,
                size: 17,
                color: AlphaColors.mist,
              ),
            ),
          if (onAi != null)
            _ToolButton(
              tip: 'AI helper',
              onTap: onAi!,
              child: const Icon(
                Icons.auto_awesome_outlined,
                size: 17,
                color: AlphaColors.mist,
              ),
            ),
          if (canEdit && !readOnly)
            _ToolButton(
              tip: 'Edit',
              onTap: onEdit,
              child: const Icon(
                Icons.edit_outlined,
                size: 17,
                color: AlphaColors.mist,
              ),
            ),
          if (!readOnly)
            _ToolButton(
              tip: 'Delete',
              onTap: onDelete,
              child: const Icon(
                Icons.delete_outline,
                size: 17,
                color: AlphaColors.warning,
              ),
            ),
        ],
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.tip,
    required this.onTap,
    required this.child,
  });

  final String tip;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(width: 32, height: 30, child: Center(child: child)),
      ),
    );
  }
}

class _SheetAction extends StatelessWidget {
  const _SheetAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? AlphaColors.warning : AlphaColors.white;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: AlphaType.body(15, color: color)),
      onTap: onTap,
    );
  }
}

/// A file picked or dropped into the composer. It is sent with the next message.
class ChatAttachment {
  ChatAttachment({
    required this.name,
    required this.path,
    required this.size,
    this.quality = 50,
  });

  final String name;

  /// Copy of the selected file kept in the app's temporary folder.
  final String path;
  final int size;

  /// Quality chosen for a photo or video: 25, 50, 75, or 100.
  int quality;
}

class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.hint,
    required this.sending,
    required this.onSend,
    required this.onPick,
    this.attachments = const [],
    this.onRemove,
    this.onQuality,
    this.uploads = const [],
    this.onPasteClipboard,
  });

  final TextEditingController controller;
  final String hint;
  final bool sending;
  final VoidCallback onSend;
  final VoidCallback onPick;
  final List<ChatAttachment> attachments;
  final ValueChanged<int>? onRemove;
  final void Function(int index, int quality)? onQuality;
  final List<ChatUpload> uploads;

  /// Returns true when a desktop paste attached a file or image.
  final Future<bool> Function()? onPasteClipboard;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

/// Everyone who can be tagged, read once per app run.
List<OfficePerson>? _taggable;
Future<List<OfficePerson>>? _taggableLoad;

@visibleForTesting
void debugRememberChatPeople(Iterable<OfficePerson> people) {
  _taggable = [...people];
}

Future<List<OfficePerson>> _loadTaggable() {
  final ready = _taggable;
  if (ready != null) return Future.value(ready);
  return _taggableLoad ??= () async {
    final people = await OfficeDirectory.people();
    _taggableLoad = null;
    if (people == null) return const <OfficePerson>[];
    final sorted = [
      for (final person in people)
        if (person.name.trim().isNotEmpty) person,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return _taggable = sorted;
  }();
}

final _tagAtCursor = RegExp(r'(?:^|\s)@([\w.]*)$');

class _ChatComposerState extends State<ChatComposer> {
  List<OfficePerson> _people = const [];

  /// Where the `@` being typed starts, or null when nobody is being tagged.
  int? _tagStart;
  List<OfficePerson> _matches = const [];
  int _highlight = 0;

  TextEditingController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onText);
    _loadTaggable().then((people) {
      if (!mounted) return;
      _people = people;
      _onText();
    });
  }

  @override
  void didUpdateWidget(ChatComposer old) {
    super.didUpdateWidget(old);
    if (old.controller == controller) return;
    old.controller.removeListener(_onText);
    controller.addListener(_onText);
  }

  @override
  void dispose() {
    controller.removeListener(_onText);
    super.dispose();
  }

  void _onText() {
    final value = controller.value;
    final cursor = value.selection.isValid && value.selection.isCollapsed
        ? value.selection.baseOffset
        : -1;
    if (cursor < 0 || cursor > value.text.length) return _closeTags();
    final match = _tagAtCursor.firstMatch(value.text.substring(0, cursor));
    if (match == null) return _closeTags();
    final query = match.group(1)!.toLowerCase();
    final starts = <OfficePerson>[];
    final contains = <OfficePerson>[];
    for (final person in _people) {
      final name = person.name.toLowerCase();
      if (query.isEmpty ||
          name.startsWith(query) ||
          name.split(RegExp(r'\s+')).any((part) => part.startsWith(query))) {
        starts.add(person);
      } else if (name.replaceAll(' ', '').contains(query)) {
        contains.add(person);
      }
    }
    final found = [...starts, ...contains].take(6).toList();
    setState(() {
      _tagStart = cursor - match.group(1)!.length - 1;
      _matches = found;
      if (_highlight >= found.length) _highlight = 0;
    });
  }

  void _closeTags() {
    if (_tagStart == null && _matches.isEmpty) return;
    setState(() {
      _tagStart = null;
      _matches = const [];
      _highlight = 0;
    });
  }

  void _tag(OfficePerson person) {
    final start = _tagStart;
    final value = controller.value;
    if (start == null) return;
    final cursor = value.selection.baseOffset;
    final insert = '@${person.name.trim()} ';
    final text = value.text.replaceRange(start, cursor, insert);
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
    _closeTags();
  }

  void _startTag() {
    final value = controller.value;
    final start = value.selection.isValid
        ? value.selection.start
        : value.text.length;
    final end = value.selection.isValid ? value.selection.end : start;
    final before = start > 0 && !value.text[start - 1].contains(RegExp(r'\s'))
        ? ' @'
        : '@';
    controller.value = TextEditingValue(
      text: value.text.replaceRange(start, end, before),
      selection: TextSelection.collapsed(offset: start + before.length),
    );
  }

  bool get _tagging => _tagStart != null && _matches.isNotEmpty;

  void _move(int by) {
    if (!_tagging) return;
    setState(() {
      _highlight = (_highlight + by) % _matches.length;
      if (_highlight < 0) _highlight += _matches.length;
    });
  }

  Future<void> _askAi(BuildContext context) async {
    final written = await showStudioSheet<String>(
      context,
      builder: (context) => _AiSheet(draft: controller.text),
    );
    if (written == null || written.trim().isEmpty || !mounted) return;
    final text = written.trim();
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Future<void> _emoji(BuildContext context) async {
    final emoji = await pickEmoji(context);
    if (emoji == null) return;
    final value = controller.value;
    final start = value.selection.isValid
        ? value.selection.start
        : value.text.length;
    final end = value.selection.isValid ? value.selection.end : start;
    final text = value.text.replaceRange(start, end, emoji);
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
  }

  bool _pasteKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final keys = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.keyV) {
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        return keys.isMetaPressed;
      }
      return keys.isControlPressed;
    }
    return defaultTargetPlatform == TargetPlatform.windows &&
        event.logicalKey == LogicalKeyboardKey.insert &&
        keys.isShiftPressed;
  }

  Future<void> _paste() async {
    if (widget.sending) return;
    final attached = await widget.onPasteClipboard?.call() ?? false;
    if (attached || !mounted) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final pasted = data?.text;
    if (pasted == null || pasted.isEmpty) return;
    final value = controller.value;
    final start = value.selection.isValid
        ? value.selection.start
        : value.text.length;
    final end = value.selection.isValid ? value.selection.end : start;
    final text = value.text.replaceRange(start, end, pasted);
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + pasted.length),
    );
  }

  Widget _pasteMenu(BuildContext context, EditableTextState state) {
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: [
        for (final item in state.contextMenuButtonItems)
          if (item.type == ContextMenuButtonType.paste)
            ContextMenuButtonItem(
              onPressed: () {
                ContextMenuController.removeAny();
                unawaited(_paste());
              },
              type: ContextMenuButtonType.paste,
            )
          else
            item,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final hint = widget.hint;
    final sending = widget.sending;
    final onSend = widget.onSend;
    final onPick = widget.onPick;
    final attachments = widget.attachments;
    final onRemove = widget.onRemove;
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
            if (_tagging)
              _TagList(
                people: _matches,
                highlight: _highlight,
                onPick: _tag,
                onHover: (index) => setState(() => _highlight = index),
              ),
            if (attachments.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var index = 0; index < attachments.length; index++)
                        _AttachmentChip(
                          file: attachments[index],
                          onRemove: sending || onRemove == null
                              ? null
                              : () => onRemove(index),
                          onQuality: sending || widget.onQuality == null
                              ? null
                              : (quality) => widget.onQuality!(index, quality),
                        ),
                    ],
                  ),
                ),
              ),
            for (final upload in widget.uploads)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${upload.stage} ${upload.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AlphaType.body(12, color: AlphaColors.mist),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          upload.stage == 'Uploading'
                              ? '${(upload.progress * 100).round()}%'
                              : '',
                          style: AlphaType.body(
                            12,
                            weight: FontWeight.w700,
                            color: AlphaColors.white,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        minHeight: 4,
                        value: upload.stage == 'Uploading'
                            ? upload.progress
                            : upload.stage == 'Sending'
                            ? 1
                            : null,
                        color: AlphaColors.white,
                        backgroundColor: AlphaColors.line,
                      ),
                    ),
                  ],
                ),
              ),
            EnterToSend(
              onSend: _tagging
                  ? () => _tag(_matches[_highlight])
                  : sending
                  ? () {}
                  : onSend,
              controller: controller,
              onEscape: _tagging ? _closeTags : null,
              onUp: _tagging ? () => _move(-1) : null,
              onDown: _tagging ? () => _move(1) : null,
              onTab: _tagging ? () => _tag(_matches[_highlight]) : null,
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) {
                  if (!chatDesktopClipboard ||
                      widget.onPasteClipboard == null ||
                      !_pasteKey(event)) {
                    return KeyEventResult.ignored;
                  }
                  unawaited(_paste());
                  return KeyEventResult.handled;
                },
                child: TextField(
                  controller: controller,
                  minLines: 1,
                  maxLines: 8,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  style: AlphaType.body(15),
                  contextMenuBuilder:
                      chatDesktopClipboard && widget.onPasteClipboard != null
                      ? _pasteMenu
                      : null,
                  decoration: InputDecoration(
                    hintText: attachments.isEmpty ? hint : 'Add a message…',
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
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 420;
                  final buttonSize = compact ? 36.0 : 40.0;
                  Widget tool({
                    required String tooltip,
                    required VoidCallback? onPressed,
                    required IconData icon,
                  }) {
                    return IconButton(
                      tooltip: tooltip,
                      onPressed: onPressed,
                      constraints: BoxConstraints.tightFor(
                        width: buttonSize,
                        height: buttonSize,
                      ),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(icon, size: 20, color: AlphaColors.mist),
                    );
                  }

                  return Row(
                    children: [
                      tool(
                        tooltip: 'Attach a file',
                        onPressed: sending ? null : onPick,
                        icon: Icons.add_circle_outline,
                      ),
                      tool(
                        tooltip: 'Emoji',
                        onPressed: () => _emoji(context),
                        icon: Icons.emoji_emotions_outlined,
                      ),
                      tool(
                        tooltip: 'Tag someone',
                        onPressed: sending ? null : _startTag,
                        icon: Icons.alternate_email,
                      ),
                      if (chatHasHover)
                        tool(
                          tooltip: 'Write with AI',
                          onPressed: sending ? null : () => _askAi(context),
                          icon: Icons.auto_awesome_outlined,
                        ),
                      Expanded(
                        child: chatHasHover && constraints.maxWidth >= 460
                            ? Padding(
                                padding: const EdgeInsets.only(
                                  left: 8,
                                  right: 10,
                                ),
                                child: Text(
                                  'Shift + Enter for a new line',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                  style: AlphaType.body(
                                    11,
                                    color: AlphaColors.mute,
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: controller,
                        builder: (context, value, _) {
                          final ready =
                              (value.text.trim().isNotEmpty ||
                                  attachments.isNotEmpty) &&
                              !sending;
                          return Material(
                            color: ready
                                ? AlphaColors.white
                                : AlphaColors.ghost,
                            borderRadius: BorderRadius.circular(8),
                            child: InkWell(
                              onTap: ready ? onSend : null,
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 36,
                                height: 32,
                                child: sending
                                    ? const Padding(
                                        padding: EdgeInsets.all(9),
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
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
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks what to write, then returns the text Gemini wrote.
class _AiSheet extends StatefulWidget {
  const _AiSheet({required this.draft});

  final String draft;

  @override
  State<_AiSheet> createState() => _AiSheetState();
}

class _AiSheetState extends State<_AiSheet> {
  final _request = TextEditingController();
  bool _busy = false;
  String? _error;
  String _streaming = '';

  @override
  void dispose() {
    _request.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final request = _request.text.trim();
    if (request.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _streaming = '';
    });
    try {
      final text = await GeminiApi.write(
        request,
        draft: widget.draft,
        onUpdate: (value) {
          if (!mounted) return;
          setState(() => _streaming = value);
        },
      );
      if (!mounted) return;
      Navigator.of(context).pop(text);
    } on GeminiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'AI could not write the message.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SheetHandle(),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(
                Icons.auto_awesome_outlined,
                size: 22,
                color: AlphaColors.white,
              ),
              const SizedBox(width: 10),
              Text('Write with AI', style: AlphaType.display(28)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            widget.draft.trim().isEmpty
                ? 'Describe the message you want. AI writes it into the message box.'
                : 'Describe what to write. The text already in the message box is included.',
            style: AlphaType.body(13, color: AlphaColors.mist),
          ),
          const SizedBox(height: 16),
          EnterToSend(
            controller: _request,
            onSend: _generate,
            child: TextField(
              controller: _request,
              autofocus: true,
              // Stays enabled so focus is kept for another try after an error.
              readOnly: _busy,
              minLines: 3,
              maxLines: 6,
              textInputAction: TextInputAction.newline,
              style: AlphaType.body(15),
              decoration: InputDecoration(
                hintText: 'For example, write a polite update that the design is ready',
                hintStyle: AlphaType.body(14, color: AlphaColors.mute),
              ),
            ),
          ),
          if (_busy && _streaming.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                child: Container(
                  width: double.infinity,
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
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: AlphaType.body(13, color: AlphaColors.warning),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: Material(
              color: _busy ? AlphaColors.ghost : AlphaColors.white,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                onTap: _busy ? null : _generate,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  child: _busy
                      ? const Center(
                          child: LoadingDots(color: AlphaColors.mist),
                        )
                      : Text(
                          'WRITE MESSAGE',
                          textAlign: TextAlign.center,
                          style: AlphaType.mark(
                            12,
                            color: AlphaColors.black,
                            tracking: 1.4,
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

/// People who match the `@` being typed.
class _TagList extends StatelessWidget {
  const _TagList({
    required this.people,
    required this.highlight,
    required this.onPick,
    required this.onHover,
  });

  final List<OfficePerson> people;
  final int highlight;
  final ValueChanged<OfficePerson> onPick;
  final ValueChanged<int> onHover;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(6, 6, 6, 0),
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: AlphaColors.ink,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
            child: Text(
              'TAG SOMEONE',
              style: AlphaType.mark(9, color: AlphaColors.mute, tracking: 1.4),
            ),
          ),
          for (var index = 0; index < people.length; index++)
            MouseRegion(
              onEnter: (_) => onHover(index),
              child: InkWell(
                onTap: () => onPick(people[index]),
                child: Container(
                  color: index == highlight
                      ? AlphaColors.ghost
                      : Colors.transparent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  child: Row(
                    children: [
                      ChatAvatar(
                        name: people[index].name,
                        employeeId: people[index].employeeId,
                        size: 24,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          people[index].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AlphaType.body(14, weight: FontWeight.w700),
                        ),
                      ),
                      if (people[index].department.trim().isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            people[index].department.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AlphaType.body(12, color: AlphaColors.mute),
                          ),
                        ),
                      ],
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

class _AttachmentChip extends StatelessWidget {
  const _AttachmentChip({required this.file, this.onRemove, this.onQuality});

  final ChatAttachment file;
  final VoidCallback? onRemove;
  final ValueChanged<int>? onQuality;

  bool get _image {
    final name = file.name.toLowerCase();
    return name.endsWith('.png') ||
        name.endsWith('.jpg') ||
        name.endsWith('.jpeg') ||
        name.endsWith('.gif') ||
        name.endsWith('.webp');
  }

  String get _size {
    final bytes = file.size;
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
    return '$bytes B';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.fromLTRB(6, 6, 2, 6),
      decoration: BoxDecoration(
        color: AlphaColors.ink,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 36,
              height: 36,
              child: _image
                  ? Image.file(
                      File(file.path),
                      fit: BoxFit.cover,
                      cacheWidth: 96,
                      errorBuilder: (context, error, stack) => const ColoredBox(
                        color: AlphaColors.panel,
                        child: Icon(
                          Icons.image_outlined,
                          size: 18,
                          color: AlphaColors.mist,
                        ),
                      ),
                    )
                  : const ColoredBox(
                      color: AlphaColors.panel,
                      child: Icon(
                        Icons.insert_drive_file_outlined,
                        size: 18,
                        color: AlphaColors.mist,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AlphaType.body(13, weight: FontWeight.w700),
                ),
                Text(_size, style: AlphaType.body(11, color: AlphaColors.mute)),
                if (ChatMedia.hasQuality(file.name))
                  PopupMenuButton<int>(
                    tooltip: 'Quality',
                    enabled: onQuality != null,
                    color: AlphaColors.ink,
                    padding: EdgeInsets.zero,
                    initialValue: file.quality,
                    onSelected: onQuality,
                    itemBuilder: (context) => [
                      for (final quality in ChatMedia.qualities)
                        PopupMenuItem(
                          value: quality,
                          child: Text('Quality $quality%'),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Quality ${file.quality}%',
                            style: AlphaType.body(
                              11,
                              color: AlphaColors.white,
                              weight: FontWeight.w700,
                            ),
                          ),
                          const Icon(
                            Icons.arrow_drop_down,
                            size: 16,
                            color: AlphaColors.white,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove',
            visualDensity: VisualDensity.compact,
            onPressed: onRemove,
            icon: const Icon(Icons.close, size: 16, color: AlphaColors.mist),
          ),
        ],
      ),
    );
  }
}
