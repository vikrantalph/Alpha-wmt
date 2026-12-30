import 'package:material_ui/material_ui.dart';

import '../../../data/firestore/office_directory.dart';
import '../../../domain/models/chat.dart';
import '../../core/alpha_theme.dart';

const chatEmoji = [
  '👍',
  '✅',
  '👀',
  '🙌',
  '🔥',
  '🎉',
  '❤️',
  '😂',
  '😀',
  '😁',
  '😊',
  '😍',
  '😎',
  '🤔',
  '😅',
  '😮',
  '😢',
  '😡',
  '🙏',
  '👏',
  '💯',
  '✨',
  '⭐',
  '🚀',
  '📌',
  '📎',
  '📷',
  '📅',
  '⏰',
  '💡',
  '⚠️',
  '❌',
  '👋',
  '🤝',
  '💪',
  '🫡',
  '🙂',
  '😴',
  '🤯',
  '🥳',
];

const quickReactions = ['✅', '👀', '🙌'];

Future<String?> pickEmoji(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (context) => Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: SizedBox(
        width: 360,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('EMOJI', style: AlphaType.mark(11, tracking: 1.4)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 2,
                runSpacing: 2,
                children: [
                  for (final item in chatEmoji)
                    InkWell(
                      onTap: () => Navigator.of(context).pop(item),
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Center(
                          child: Text(
                            item,
                            style: const TextStyle(fontSize: 22),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class PeopleDialog extends StatefulWidget {
  const PeopleDialog({
    super.key,
    required this.people,
    required this.me,
    this.title = 'NEW MESSAGE',
    this.exclude = const {},
    this.includeBlocked = false,
    this.showClose = false,
    this.includeNotes = false,
  });

  final List<OfficePerson> people;
  final String me;
  final String title;

  /// Chat keys of people who should not be offered.
  final Set<String> exclude;
  final bool includeBlocked;
  final bool showClose;

  /// Offer the signed-in person's own notes chat.
  final bool includeNotes;

  @override
  State<PeopleDialog> createState() => _PeopleDialogState();
}

class _PeopleDialogState extends State<PeopleDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final notes = OfficePerson(
      employeeId: widget.me,
      name: notesTitle,
      blocked: false,
      deviceLocked: false,
    );
    final showNotes =
        widget.includeNotes &&
        (query.isEmpty ||
            notesTitle.toLowerCase().contains(query) ||
            'you'.contains(query) ||
            'notes'.contains(query));
    final shown = [
      if (showNotes) notes,
      for (final person in widget.people)
        if (person.employeeId.trim().toUpperCase() != widget.me &&
            (widget.includeBlocked || !person.blocked) &&
            !widget.exclude.contains(person.employeeId.trim().toUpperCase()) &&
            (query.isEmpty ||
                person.name.toLowerCase().contains(query) ||
                person.employeeId.toLowerCase().contains(query)))
          person,
    ];
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: SizedBox(
        width: 420,
        height: 520,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.showClose)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        style: AlphaType.mark(12, tracking: 1.4),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.close,
                        size: 20,
                        color: AlphaColors.white,
                      ),
                    ),
                  ],
                )
              else
                Text(widget.title, style: AlphaType.mark(12, tracking: 1.4)),
              const SizedBox(height: 12),
              TextField(
                autofocus: true,
                style: AlphaType.body(15),
                decoration: const InputDecoration(hintText: 'Find a person'),
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: shown.isEmpty
                    ? Center(
                        child: Text(
                          'Nobody matches.',
                          style: AlphaType.body(14, color: AlphaColors.mist),
                        ),
                      )
                    : ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (context, index) {
                          final person = shown[index];
                          final notesRow =
                              widget.includeNotes &&
                              person.employeeId.trim().toUpperCase() ==
                                  widget.me;
                          final detail = notesRow
                              ? 'Only you'
                              : [
                                  person.employeeId,
                                  if (person.department.isNotEmpty)
                                    person.department,
                                  if (person.blocked) 'Blocked',
                                ].join(' · ');
                          return ListTile(
                            title: Text(person.name, style: AlphaType.body(15)),
                            subtitle: Text(
                              detail,
                              style: AlphaType.body(
                                12,
                                color: AlphaColors.mist,
                              ),
                            ),
                            onTap: () => Navigator.of(context).pop(person),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChannelDialog extends StatefulWidget {
  const ChannelDialog({
    super.key,
    required this.onCreate,
    required this.people,
    required this.me,
  });

  /// Returns null on success, or the reason the channel was not created.
  final Future<String?> Function(
    String name,
    String topic,
    bool private,
    Map<String, String> invite,
  )
  onCreate;
  final List<OfficePerson> people;
  final String me;

  @override
  State<ChannelDialog> createState() => _ChannelDialogState();
}

class _ChannelDialogState extends State<ChannelDialog> {
  final _name = TextEditingController();
  final _topic = TextEditingController();
  bool _busy = false;
  bool _private = false;
  final Map<String, String> _invite = {};
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _topic.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final failure = await widget.onCreate(
      _name.text,
      _topic.text,
      _private,
      _invite,
    );
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _busy = false;
        _error = failure;
      });
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _addPerson() async {
    final person = await showDialog<OfficePerson>(
      context: context,
      builder: (context) => PeopleDialog(
        people: widget.people,
        me: widget.me,
        title: 'ADD PEOPLE',
        exclude: _invite.keys.toSet(),
      ),
    );
    if (person == null || !mounted) return;
    setState(() {
      _invite[person.employeeId.trim().toUpperCase()] = person.name;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: SizedBox(
        width: 420,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('NEW CHANNEL', style: AlphaType.mark(12, tracking: 1.4)),
              const SizedBox(height: 14),
              TextField(
                controller: _name,
                autofocus: true,
                style: AlphaType.body(15),
                decoration: InputDecoration(
                  hintText: 'Name, like design-team',
                  prefixText: _private ? null : '# ',
                  prefixIcon: _private
                      ? const Icon(
                          Icons.lock_outline,
                          size: 18,
                          color: AlphaColors.mist,
                        )
                      : null,
                ),
                onSubmitted: (_) => _create(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _topic,
                style: AlphaType.body(15),
                decoration: const InputDecoration(
                  hintText: 'What is it about? (optional)',
                ),
                onSubmitted: (_) => _create(),
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                value: _private,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _private = value),
                contentPadding: EdgeInsets.zero,
                activeThumbColor: AlphaColors.black,
                activeTrackColor: AlphaColors.white,
                title: Text('Make private', style: AlphaType.body(15)),
                subtitle: Text(
                  _private
                      ? 'Only invited people and admins can see it. Members '
                            'can add or remove people.'
                      : 'Everyone can find and read it.',
                  style: AlphaType.body(12, color: AlphaColors.mist),
                ),
              ),
              if (_private) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final entry in _invite.entries)
                      InputChip(
                        label: Text(entry.value, style: AlphaType.body(13)),
                        onDeleted: () =>
                            setState(() => _invite.remove(entry.key)),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.person_add_alt, size: 16),
                      label: Text('Add people', style: AlphaType.body(13)),
                      onPressed: _busy ? null : _addPerson,
                    ),
                  ],
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: AlphaType.body(13, color: AlphaColors.warning),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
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
                    onPressed: _busy ? null : _create,
                    child: Text(
                      _busy ? 'CREATING' : 'CREATE',
                      style: AlphaType.mark(12, tracking: 1.2),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MembersDialog extends StatelessWidget {
  const MembersDialog({
    super.key,
    required this.name,
    required this.listenable,
    required this.members,
    required this.online,
    required this.me,
    this.onAdd,
    this.onRemove,
  });

  final String name;

  /// Rebuilds the list while the dialog is open.
  final Listenable listenable;
  final Map<String, String> Function() members;
  final Set<String> Function() online;
  final String me;

  /// Null when the list is view only.
  final VoidCallback? onAdd;
  final void Function(String id, String name)? onRemove;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: SizedBox(
        width: 420,
        height: 520,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: ListenableBuilder(
            listenable: listenable,
            builder: (context, _) {
              final active = online();
              final list = members().entries.toList()
                ..sort((a, b) => a.value.compareTo(b.value));
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.lock_outline,
                        size: 16,
                        color: AlphaColors.mist,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          name,
                          style: AlphaType.body(16, weight: FontWeight.w700),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, size: 20),
                      ),
                    ],
                  ),
                  Text(
                    '${list.length} ${list.length == 1 ? 'MEMBER' : 'MEMBERS'}',
                    style: AlphaType.mark(11, tracking: 1.4),
                  ),
                  const SizedBox(height: 8),
                  if (onAdd != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const CircleAvatar(
                        backgroundColor: AlphaColors.white,
                        foregroundColor: AlphaColors.black,
                        child: Icon(Icons.person_add_alt, size: 18),
                      ),
                      title: Text('Add people', style: AlphaType.body(15)),
                      onTap: onAdd,
                    ),
                  const Divider(color: AlphaColors.line, height: 1),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final entry in list)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              entry.key == me
                                  ? '${entry.value} (you)'
                                  : entry.value,
                              style: AlphaType.body(15),
                            ),
                            subtitle: Text(
                              active.contains(entry.key)
                                  ? '${entry.key} · Active'
                                  : entry.key,
                              style: AlphaType.body(
                                12,
                                color: active.contains(entry.key)
                                    ? AlphaColors.online
                                    : AlphaColors.mist,
                              ),
                            ),
                            trailing: onRemove == null
                                ? null
                                : TextButton(
                                    onPressed: () =>
                                        onRemove!(entry.key, entry.value),
                                    child: Text(
                                      entry.key == me ? 'LEAVE' : 'REMOVE',
                                      style: AlphaType.mark(
                                        11,
                                        color: AlphaColors.mist,
                                        tracking: 1.2,
                                      ),
                                    ),
                                  ),
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Pick a channel, DM, or person to forward a message to.
Future<ChatRoom?> pickForwardTarget(
  BuildContext context, {
  required List<ChatRoom> rooms,
  required List<OfficePerson> people,
  required String me,
  String? excludeRoomId,
}) {
  return showDialog<ChatRoom>(
    context: context,
    builder: (context) => _ForwardDialog(
      rooms: rooms,
      people: people,
      me: me,
      excludeRoomId: excludeRoomId,
    ),
  );
}

class _ForwardDialog extends StatefulWidget {
  const _ForwardDialog({
    required this.rooms,
    required this.people,
    required this.me,
    this.excludeRoomId,
  });

  final List<ChatRoom> rooms;
  final List<OfficePerson> people;
  final String me;
  final String? excludeRoomId;

  @override
  State<_ForwardDialog> createState() => _ForwardDialogState();
}

class _ForwardDialogState extends State<_ForwardDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final me = chatKey(widget.me);
    final knownPeers = {
      for (final room in widget.rooms)
        if (room.peerId.isNotEmpty) room.peerId,
    };
    final rooms = [
      for (final room in widget.rooms)
        if (room.id != widget.excludeRoomId &&
            (query.isEmpty ||
                room.name.toLowerCase().contains(query) ||
                room.title.toLowerCase().contains(query)))
          room,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final people = [
      for (final person in widget.people)
        if (chatKey(person.employeeId) != me &&
            !person.blocked &&
            !knownPeers.contains(chatKey(person.employeeId)) &&
            (query.isEmpty ||
                person.name.toLowerCase().contains(query) ||
                person.employeeId.toLowerCase().contains(query)))
          person,
    ];
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: SizedBox(
        width: 420,
        height: 520,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('FORWARD TO', style: AlphaType.mark(12, tracking: 1.4)),
              const SizedBox(height: 12),
              TextField(
                autofocus: true,
                style: AlphaType.body(15),
                decoration: const InputDecoration(
                  hintText: 'Find a channel or person',
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: rooms.isEmpty && people.isEmpty
                    ? Center(
                        child: Text(
                          'Nobody matches.',
                          style: AlphaType.body(14, color: AlphaColors.mist),
                        ),
                      )
                    : ListView(
                        children: [
                          if (rooms.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
                              child: Text(
                                'CONVERSATIONS',
                                style: AlphaType.mark(
                                  10,
                                  color: AlphaColors.mute,
                                  tracking: 1.4,
                                ),
                              ),
                            ),
                            for (final room in rooms)
                              ListTile(
                                leading: Icon(
                                  room.isChannel
                                      ? (room.isPrivate
                                            ? Icons.lock_outline
                                            : Icons.tag)
                                      : Icons.person_outline,
                                  size: 20,
                                  color: AlphaColors.mist,
                                ),
                                title: Text(
                                  room.isChannel ? room.title : room.name,
                                  style: AlphaType.body(15),
                                ),
                                subtitle:
                                    room.isChannel && room.topic.isNotEmpty
                                    ? Text(
                                        room.topic,
                                        style: AlphaType.body(
                                          12,
                                          color: AlphaColors.mist,
                                        ),
                                      )
                                    : null,
                                onTap: () => Navigator.of(context).pop(room),
                              ),
                          ],
                          if (people.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                              child: Text(
                                'PEOPLE',
                                style: AlphaType.mark(
                                  10,
                                  color: AlphaColors.mute,
                                  tracking: 1.4,
                                ),
                              ),
                            ),
                            for (final person in people)
                              ListTile(
                                leading: const Icon(
                                  Icons.person_outline,
                                  size: 20,
                                  color: AlphaColors.mist,
                                ),
                                title: Text(
                                  person.name,
                                  style: AlphaType.body(15),
                                ),
                                subtitle: Text(
                                  person.department.isEmpty
                                      ? person.employeeId
                                      : '${person.employeeId} · ${person.department}',
                                  style: AlphaType.body(
                                    12,
                                    color: AlphaColors.mist,
                                  ),
                                ),
                                onTap: () {
                                  final peer = chatKey(person.employeeId);
                                  Navigator.of(context).pop(
                                    ChatRoom(
                                      id: directRoomId(me, peer),
                                      kind: ChatKind.direct,
                                      name: person.name,
                                      peerId: peer,
                                    ),
                                  );
                                },
                              ),
                          ],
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
