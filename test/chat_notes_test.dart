import 'package:alpha_wmt/data/chat/chat_directory.dart';
import 'package:alpha_wmt/data/firestore/office_directory.dart';
import 'package:alpha_wmt/domain/models/chat.dart';
import 'package:alpha_wmt/ui/features/chat/chat_dialogs.dart';
import 'package:alpha_wmt/ui/features/chat/chat_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _NotesDesk extends ChatDirectory {
  _NotesDesk() : super(meId: 'AT05', meName: 'Vikrant') {
    ready = true;
  }

  @override
  Future<void> openRoom(ChatRoom room) async {
    openId = room.id;
    opened = room;
    notifyListeners();
  }
}

void main() {
  test('a chat with yourself uses one notes room', () {
    expect(notesRoomId('at05'), 'dm_AT05__AT05');
    expect(isNotesRoomId('dm_AT05__AT05'), isTrue);
    expect(isNotesRoomId(directRoomId('AT05', 'AT02')), isFalse);
  });

  test('a saved notes inbox is titled My Notes (You)', () {
    final room = ChatRoom.fromInbox('dm_AT05__AT05', {
      'peer_id': 'AT05',
      'peer_name': 'Vikrant',
      'last_text': 'Buy milk',
    });
    expect(room, isNotNull);
    expect(room!.name, notesTitle);
    expect(room.peerId, 'AT05');
    expect(room.lastText, 'Buy milk');
  });

  testWidgets('new message offers My Notes (You)', (tester) async {
    OfficePerson? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              picked = await showDialog<OfficePerson>(
                context: context,
                builder: (context) => PeopleDialog(
                  people: const [
                    OfficePerson(
                      employeeId: 'AT02',
                      name: 'Riya',
                      blocked: false,
                      deviceLocked: false,
                    ),
                  ],
                  me: 'AT05',
                  includeNotes: true,
                ),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text(notesTitle), findsOneWidget);
    expect(find.text('Only you'), findsOneWidget);
    await tester.tap(find.text(notesTitle));
    await tester.pumpAndSettle();
    expect(picked?.employeeId, 'AT05');
    expect(picked?.name, notesTitle);
  });

  testWidgets('chat lists My Notes (You) before any note is sent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final desk = _NotesDesk();
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: ChatView(desk: desk))),
    );
    expect(find.text(notesTitle), findsOneWidget);
    await tester.tap(find.text(notesTitle));
    await tester.pump();
    expect(desk.openId, notesRoomId('AT05'));
    expect(find.text('Only you'), findsOneWidget);
    expect(
      find.textContaining('This is the beginning of My Notes'),
      findsOneWidget,
    );
  });
}
