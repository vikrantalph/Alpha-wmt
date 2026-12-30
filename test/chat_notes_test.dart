import 'package:alpha_wmt/data/chat/chat_directory.dart';
import 'package:alpha_wmt/data/chat/message_log.dart';
import 'package:alpha_wmt/data/firestore/office_directory.dart';
import 'package:alpha_wmt/domain/models/chat.dart';
import 'package:alpha_wmt/ui/features/chat/chat_dialogs.dart';
import 'package:alpha_wmt/ui/features/chat/chat_view.dart';
import 'package:flutter/gestures.dart';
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
    log = MessageLog();
    notifyListeners();
  }

  @override
  Future<void> toggleCheck(ChatMessage message) async {
    log.upsert(
      ChatMessage(
        id: message.id,
        roomId: message.roomId,
        senderId: message.senderId,
        senderName: message.senderName,
        text: message.text,
        at: message.at,
        rev: message.rev + 1,
        checked: !message.checked,
      ),
    );
    notifyListeners();
  }

  @override
  Future<void> unstarNote(ChatMessage message) async {
    log.upsert(
      ChatMessage(
        id: message.id,
        roomId: message.roomId,
        senderId: message.senderId,
        senderName: message.senderName,
        text: message.text,
        at: message.at,
        rev: message.rev + 1,
        deleted: true,
        starred: true,
        starFromName: message.starFromName,
        starAt: message.starAt,
        starRoom: message.starRoom,
        starMessage: message.starMessage,
      ),
    );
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

  test('a checked note is read back from the database', () {
    final message = ChatMessage.fromDatabase('n1', {
      'sender_id': 'AT05',
      'sender_name': 'Vikrant',
      'text': 'Buy milk',
      'at': 1000,
      'rev': 1000,
      'checked': true,
    }, roomId: notesRoomId('AT05'));
    expect(message, isNotNull);
    expect(message!.checked, isTrue);
  });

  testWidgets('my notes give check, edit, and delete on a note I added', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final desk = _NotesDesk();
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: ChatView(desk: desk))),
    );
    await tester.tap(find.text(notesTitle));
    await tester.pump();
    desk.log.upsert(
      ChatMessage(
        id: 'note1',
        roomId: notesRoomId('AT05'),
        senderId: 'AT05',
        senderName: 'Vikrant',
        text: 'Buy milk',
        at: 1000,
        rev: 1000,
      ),
    );
    desk.notifyListeners();
    await tester.pump();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('note1'))));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Check'), findsOneWidget);
    expect(find.byTooltip('Edit'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsOneWidget);
    expect(find.byTooltip('Star'), findsNothing);
    expect(find.byTooltip('Forward'), findsNothing);
    expect(find.byTooltip('Reply in thread'), findsNothing);

    await tester.tap(find.byTooltip('Check'));
    await tester.pump();
    expect(desk.log.byId('note1')?.checked, isTrue);
    expect(find.byIcon(Icons.check), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a starred note gives unstar and delete', (tester) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final desk = _NotesDesk();
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: ChatView(desk: desk))),
    );
    await tester.tap(find.text(notesTitle));
    await tester.pump();
    desk.log.upsert(
      ChatMessage(
        id: 'star1',
        roomId: notesRoomId('AT05'),
        senderId: 'AT05',
        senderName: 'Vikrant',
        text: 'Please review the cut',
        at: 1000,
        rev: 1000,
        starred: true,
        starFromName: 'Riya',
        starAt: 1000,
        starRoom: 'general',
        starMessage: 'a',
      ),
    );
    desk.notifyListeners();
    await tester.pump();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('star1'))));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Unstar'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsOneWidget);
    expect(find.byTooltip('Check'), findsNothing);
    expect(find.byTooltip('Edit'), findsNothing);

    await tester.tap(find.byTooltip('Unstar'));
    await tester.pump();
    expect(find.text('Please review the cut'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
