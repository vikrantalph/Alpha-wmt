import 'package:alpha_wmt/data/chat/chat_directory.dart';
import 'package:alpha_wmt/data/chat/chat_pager.dart';
import 'package:alpha_wmt/domain/models/chat.dart';
import 'package:alpha_wmt/ui/features/chat/chat_viewer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _room = ChatRoom(
  id: 'dm1',
  kind: ChatKind.direct,
  name: 'Riya',
  peerId: 'EMP2',
);

ChatRow _row(
  DateTime when,
  String text, {
  String thread = '',
  int skew = 0,
  String room = 'dm1',
}) {
  final at = when.millisecondsSinceEpoch;
  final key = '${pushKeyAt(at + skew)}AAAAAAAAAAAA';
  return (
    key: key,
    message: ChatMessage(
      id: key,
      roomId: room,
      senderId: 'EMP1',
      senderName: 'Vikrant',
      text: text,
      at: at,
      rev: at,
      threadId: thread,
    ),
  );
}

class _Store {
  _Store(this.rows);

  final List<ChatRow> rows;
  int reads = 0;
  bool fail = false;

  Future<List<ChatRow>> fetch({
    String? from,
    String? before,
    required int limit,
    String? room,
  }) async {
    reads++;
    if (fail) throw StateError('offline');
    final hits =
        rows
            .where(
              (row) =>
                  (room == null || row.message!.roomId == room) &&
                  (from == null || row.key.compareTo(from) >= 0) &&
                  (before == null || row.key.compareTo(before) < 0),
            )
            .toList()
          ..sort((a, b) => a.key.compareTo(b.key));
    return hits.length > limit ? hits.sublist(hits.length - limit) : hits;
  }
}

class _Desk extends ChatDirectory {
  _Desk(this.store) : super(meId: 'EMP1', meName: 'Vikrant', readOnly: true);

  final _Store store;

  @override
  Future<List<ChatRow>> fetchRows(
    String roomId, {
    String? from,
    String? before,
    required int limit,
  }) => store.fetch(from: from, before: before, limit: limit, room: roomId);

  @override
  Future<void> start() async => ready = true;

  void seed(List<ChatRoom> rooms) => seedRooms(rooms);

  @override
  Future<void> openRoom(ChatRoom room) {
    openId = room.id;
    opened = room;
    return loadPages(room.id);
  }
}

List<String> _texts(ChatPager pager) => [for (final m in pager.page) m.text];

void main() {
  final base = DateTime(2026, 12, 10, 9);
  DateTime minute(int i) => base.add(Duration(minutes: i));

  test('push keys match the Firebase encoding', () {
    expect(pushKeyAt(0), '--------');
    expect(pushKeyAt(64), '------0-');
  });

  test('pages hold only top-level messages and are read once', () async {
    final store = _Store([
      for (var i = 0; i < 12; i++)
        _row(minute(i), 'm$i', thread: i.isOdd ? 'parent' : ''),
    ]);
    final pager = ChatPager(store.fetch, size: 4);
    await pager.first();
    expect(_texts(pager), ['m10', 'm8', 'm6', 'm4']);
    expect(pager.hasOlder, isTrue);
    expect(pager.hasNewer, isFalse);
    await pager.older();
    expect(_texts(pager), ['m2', 'm0']);
    expect(pager.hasOlder, isFalse);
    final reads = store.reads;
    pager.newer();
    await pager.older();
    expect(store.reads, reads);
    expect(pager.index, 1);
  });

  test('a failed read can be tried again', () async {
    final store = _Store([for (var i = 0; i < 5; i++) _row(minute(i), '$i')]);
    final pager = ChatPager(store.fetch, size: 3);
    await pager.first();
    store.fail = true;
    await expectLater(pager.older(), throwsStateError);
    expect(pager.index, 0);
    store.fail = false;
    await pager.older();
    expect(_texts(pager), ['1', '0']);
  });

  test('dates keep whole days by server time', () async {
    final store = _Store([
      _row(DateTime(2026, 12, 9, 23, 59), 'before'),
      _row(DateTime(2026, 12, 10, 0, 1), 'early', skew: -3600000),
      _row(DateTime(2026, 12, 11, 23, 59), 'late', skew: 600000),
      _row(DateTime(2026, 12, 12), 'after'),
    ]);
    final pager = ChatPager(
      store.fetch,
      dates: ChatDates(DateTime(2026, 12, 10), DateTime(2026, 12, 11)),
    );
    await pager.first();
    expect(_texts(pager), ['late', 'early']);
  });

  testWidgets('viewers filter chats by date and page through messages', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final old = DateTime(now.year, now.month, now.day - 20, 10);
    final recent = DateTime(now.year, now.month, now.day - 3, 10);
    final desk = _Desk(
      _Store([
        for (var i = 0; i < 60; i++)
          _row(old.add(Duration(minutes: i)), 'note $i.'),
        _row(recent, 'fresh', room: 'dm2'),
        _row(now, 'later', room: 'dm2'),
      ]),
    );
    desk.seed([
      ChatRoom(
        id: _room.id,
        kind: ChatKind.direct,
        name: 'Riya',
        peerId: 'EMP2',
        lastRev: old.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      ),
      ChatRoom(
        id: 'dm2',
        kind: ChatKind.direct,
        name: 'Kabir',
        peerId: 'EMP3',
        lastRev: now.millisecondsSinceEpoch,
      ),
    ]);
    await tester.pumpWidget(
      MaterialApp(home: ChatViewerPage(createDesk: () => desk)),
    );

    await tester.tap(find.text('Filter by date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yesterday'));
    await tester.pumpAndSettle();
    expect(find.text('No chats on these dates.'), findsOneWidget);
    expect(find.text('Kabir'), findsNothing);

    await desk.filterDates(ChatDates(recent, recent));
    await tester.pumpAndSettle();
    expect(find.text('Kabir'), findsOneWidget);
    expect(find.text('Riya'), findsNothing);
    await tester.tap(find.text('Kabir'));
    await tester.pumpAndSettle();
    expect(find.text('Page 1 · 1 message'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear date filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Riya'));
    await tester.pumpAndSettle();
    expect(find.text('Page 1 · 50 messages'), findsOneWidget);

    await tester.tap(find.text('Older'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 · 10 messages'), findsOneWidget);
    expect(find.textContaining('note 9.', findRichText: true), findsWidgets);

    await tester.tap(find.text('Newer'));
    await tester.pumpAndSettle();
    expect(find.text('Page 1 · 50 messages'), findsOneWidget);

    await tester.tap(find.text('Filter by date'));
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(OutlinedButton),
          )
          .at(4),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('APPLY'));
    await tester.pumpAndSettle();
    expect(desk.dates, isNotNull);
    expect(desk.opened, isNull);
    expect(find.text('Kabir'), findsOneWidget);
  });
}
