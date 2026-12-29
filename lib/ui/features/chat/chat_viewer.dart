import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../app_const.dart';
import '../../../data/chat/chat_directory.dart';
import '../../../data/chat/chat_pager.dart';
import '../../../data/firestore/app_const_directory.dart';
import '../../../data/firestore/office_directory.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';
import 'chat_dialogs.dart';
import 'chat_view.dart';

/// Asks [adminId] whose chats to open, checks the admin password, then shows
/// that person's chats on a view-only screen.
Future<void> openChatViewer(
  BuildContext context, {
  required String adminId,
  required Future<List<OfficePerson>> people,
  ChatDirectory Function(String id, String name)? createDesk,
}) async {
  final settings = AppConstDirectory.ensure();
  final everyone = await people;
  await settings;
  if (!context.mounted) return;
  final person = await showDialog<OfficePerson>(
    context: context,
    builder: (context) => PeopleDialog(
      people: [
        for (final person in everyone)
          if (!AppConst.isAdmin(person.employeeId)) person,
      ],
      me: adminId.trim().toUpperCase(),
      title: 'WHOSE CHATS DO YOU WANT TO VIEW?',
      includeBlocked: true,
      showClose: true,
    ),
  );
  if (person == null || !context.mounted || !AppConst.isAdmin(adminId)) return;
  final name = person.name.trim().isEmpty
      ? person.employeeId.trim()
      : person.name.trim();
  final allowed = await showDialog<bool>(
    context: context,
    builder: (context) => _PasswordDialog(adminId: adminId, name: name),
  );
  if (allowed != true || !context.mounted) return;
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (context) => ChatViewerPage(
        createDesk: () =>
            createDesk?.call(person.employeeId, name) ??
            ChatDirectory(
              meId: person.employeeId,
              meName: name,
              readOnly: true,
            ),
      ),
    ),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.adminId, required this.name});

  final String adminId;
  final String name;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();
  final _focus = FocusNode();
  String? _problem;

  @override
  void dispose() {
    _password.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    if (_password.text.isEmpty) return;
    final expected = AppConst.adminPassword;
    if (expected.isNotEmpty &&
        _password.text == expected &&
        AppConst.isAdmin(widget.adminId)) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _problem = expected.isEmpty
          ? 'Admin password is not set.'
          : 'Wrong password.';
    });
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    return AlertDialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AlphaColors.line),
      ),
      title: Text(
        'Admin password',
        style: AlphaType.body(18, weight: FontWeight.w800),
      ),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Enter the admin password to view ${widget.name}'s chats.",
              style: AlphaType.body(14, color: AlphaColors.mist),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _password,
              focusNode: _focus,
              autofocus: true,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              style: AlphaType.body(15),
              decoration: const InputDecoration(hintText: 'Password'),
              onChanged: (_) => setState(() => _problem = null),
              onSubmitted: (_) => _submit(),
            ),
            if (problem != null) ...[
              const SizedBox(height: 10),
              Text(
                problem,
                style: AlphaType.body(13, color: AlphaColors.warning),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            'CANCEL',
            style: AlphaType.mark(12, color: AlphaColors.mist, tracking: 1.2),
          ),
        ),
        TextButton(
          onPressed: _password.text.isEmpty ? null : _submit,
          child: Text(
            'VIEW',
            style: AlphaType.mark(
              12,
              color: _password.text.isEmpty
                  ? AlphaColors.mute
                  : AlphaColors.white,
              tracking: 1.2,
            ),
          ),
        ),
      ],
    );
  }
}

/// One person's chats as they see them, without any way to change them.
class ChatViewerPage extends StatefulWidget {
  const ChatViewerPage({super.key, required this.createDesk});

  /// Called once. The page starts and disposes the returned desk.
  final ChatDirectory Function() createDesk;

  @override
  State<ChatViewerPage> createState() => _ChatViewerPageState();
}

class _ChatViewerPageState extends State<ChatViewerPage> {
  late final ChatDirectory _desk;

  @override
  void initState() {
    super.initState();
    _desk = widget.createDesk();
    assert(_desk.readOnly);
    unawaited(_desk.start());
  }

  @override
  void dispose() {
    _desk.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AlphaColors.black,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              height: 56,
              padding: const EdgeInsets.fromLTRB(8, 0, 20, 0),
              decoration: const BoxDecoration(
                color: AlphaColors.ink,
                border: Border(bottom: BorderSide(color: AlphaColors.line)),
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back to my chats',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(
                      Icons.arrow_back,
                      color: AlphaColors.white,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      "${_desk.meName}'s chats",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(17, weight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.6,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: ListenableBuilder(
                        listenable: _desk,
                        builder: (context, _) => ChatDateFilter(desk: _desk),
                      ),
                    ),
                  ),
                  if (MediaQuery.sizeOf(context).width >= 760) ...[
                    const SizedBox(width: 16),
                    Text(
                      'VIEW ONLY',
                      style: AlphaType.mark(
                        11,
                        color: AlphaColors.mist,
                        tracking: 1.4,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(child: ChatView(desk: _desk)),
          ],
        ),
      ),
    );
  }
}

String _day(DateTime day) => '${day.day} ${monthShort(day)} ${day.year}';

String _datesLabel(ChatDates dates) {
  if (isSameDay(dates.from, dates.to)) return _day(dates.from);
  return '${_day(dates.from)} – ${_day(dates.to)}';
}

ButtonStyle _barButton() => OutlinedButton.styleFrom(
  foregroundColor: AlphaColors.white,
  disabledForegroundColor: AlphaColors.ghost,
  side: const BorderSide(color: AlphaColors.line),
  padding: const EdgeInsets.symmetric(horizontal: 12),
);

/// Picks the days whose chats are listed and read.
class ChatDateFilter extends StatelessWidget {
  const ChatDateFilter({super.key, required this.desk});

  final ChatDirectory desk;

  Future<void> _pickDates(BuildContext context) async {
    final picked = await showDialog<ChatDates>(
      context: context,
      builder: (context) => _DatesDialog(current: desk.dates),
    );
    if (picked != null) await desk.filterDates(picked);
  }

  @override
  Widget build(BuildContext context) {
    final dates = desk.dates;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          onPressed: () => _pickDates(context),
          style: _barButton(),
          icon: const Icon(Icons.calendar_today_outlined, size: 16),
          label: Text(dates == null ? 'Filter by date' : _datesLabel(dates)),
        ),
        if (dates != null)
          IconButton(
            tooltip: 'Clear date filter',
            onPressed: () => desk.filterDates(null),
            icon: const Icon(Icons.close, size: 18, color: AlphaColors.mist),
          ),
      ],
    );
  }
}

/// Page controls under a viewed conversation.
class ChatPageBar extends StatelessWidget {
  const ChatPageBar({super.key, required this.desk});

  final ChatDirectory desk;

  @override
  Widget build(BuildContext context) {
    final pager = desk.pager;
    final busy = desk.loadingPage;
    final count = pager?.page.length ?? 0;
    return Container(
      width: double.infinity,
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AlphaColors.line)),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton.icon(
              onPressed: !busy && (pager?.hasOlder ?? false)
                  ? desk.olderPage
                  : null,
              style: _barButton(),
              icon: const Icon(Icons.chevron_left, size: 18),
              label: const Text('Older'),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                busy
                    ? 'Loading…'
                    : 'Page ${(pager?.index ?? 0) + 1} · $count '
                          '${count == 1 ? 'message' : 'messages'}',
                style: AlphaType.body(13, color: AlphaColors.mist),
              ),
            ),
            OutlinedButton.icon(
              onPressed: !busy && (pager?.hasNewer ?? false)
                  ? desk.newerPage
                  : null,
              style: _barButton(),
              iconAlignment: IconAlignment.end,
              icon: const Icon(Icons.chevron_right, size: 18),
              label: const Text('Newer'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Stands in for the message list while it loads or has nothing to show.
class ChatPageStatus extends StatelessWidget {
  const ChatPageStatus({super.key, required this.desk});

  final ChatDirectory desk;

  @override
  Widget build(BuildContext context) {
    if (desk.loadingPage) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: AlphaColors.mist,
          ),
        ),
      );
    }
    if (desk.error != null) {
      return Center(
        child: OutlinedButton(
          onPressed: desk.retryPage,
          style: _barButton(),
          child: const Text('Try again'),
        ),
      );
    }
    return Center(
      child: Text(
        desk.dates == null ? 'No messages yet.' : 'No messages on these dates.',
        style: AlphaType.body(15, color: AlphaColors.mist),
      ),
    );
  }
}

class _DatesDialog extends StatefulWidget {
  const _DatesDialog({this.current});

  final ChatDates? current;

  @override
  State<_DatesDialog> createState() => _DatesDialogState();
}

class _DatesDialogState extends State<_DatesDialog> {
  final _today = dateOnly(DateTime.now());
  late DateTime _from = widget.current?.from ?? _today;
  late DateTime _to = widget.current?.to ?? _today;

  DateTime _ago(int days) =>
      DateTime(_today.year, _today.month, _today.day - days);

  void _apply(DateTime from, DateTime to) =>
      Navigator.of(context).pop(ChatDates(from, to));

  Future<void> _pick({required bool from}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: from ? _from : _to,
      firstDate: DateTime(2024),
      lastDate: _today,
      helpText: from ? 'FROM' : 'TO',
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
    setState(() {
      if (from) {
        // A single chosen day moves as one, so one pick filters one day.
        final single = isSameDay(_from, _to);
        _from = dateOnly(picked);
        if (single || _to.isBefore(_from)) _to = _from;
      } else {
        _to = dateOnly(picked);
        if (_from.isAfter(_to)) _from = _to;
      }
    });
  }

  Widget _field(String label, DateTime day, {required bool from}) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.4),
          ),
          const SizedBox(height: 6),
          OutlinedButton(
            onPressed: () => _pick(from: from),
            style: _barButton(),
            child: Text(_day(day)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final quick = {
      'Today': (_today, _today),
      'Yesterday': (_ago(1), _ago(1)),
      'Last 7 days': (_ago(6), _today),
      'Last 30 days': (_ago(29), _today),
    };
    return AlertDialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AlphaColors.line),
      ),
      title: Text(
        'Filter by date',
        style: AlphaType.body(18, weight: FontWeight.w800),
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in quick.entries)
                  OutlinedButton(
                    onPressed: () => _apply(entry.value.$1, entry.value.$2),
                    style: _barButton(),
                    child: Text(entry.key),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                _field('FROM', _from, from: true),
                const SizedBox(width: 12),
                _field('TO', _to, from: false),
              ],
            ),
          ],
        ),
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
          onPressed: () => _apply(_from, _to),
          child: Text('APPLY', style: AlphaType.mark(12, tracking: 1.2)),
        ),
      ],
    );
  }
}
