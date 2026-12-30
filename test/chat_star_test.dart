import 'package:alpha_wmt/data/chat/chat_directory.dart';
import 'package:alpha_wmt/data/chat/message_log.dart';
import 'package:alpha_wmt/domain/models/chat.dart';
import 'package:alpha_wmt/ui/features/chat/chat_message.dart';
import 'package:alpha_wmt/ui/features/chat/chat_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StarDesk extends ChatDirectory {
  _StarDesk() : super(meId: 'EMP1', meName: 'Vikrant') {
    ready = true;
  }

  @override
  Future<void> openRoom(ChatRoom room) async {
    openId = room.id;
    opened = room;
    log = MessageLog();
    notifyListeners();
  }
}

ChatMessage _starred() => ChatMessage(
  id: 'n1',
  roomId: notesRoomId('EMP1'),
  senderId: 'EMP1',
  senderName: 'Vikrant',
  text: 'Please review the cut',
  at: DateTime(2026, 12, 30, 17, 29).millisecondsSinceEpoch,
  rev: 1,
  starred: true,
  starFromName: 'Riya',
  starAt: DateTime(2026, 12, 30, 17, 29).millisecondsSinceEpoch,
  starRoom: 'general',
  starMessage: 'a',
);

void main() {
  test('a starred notes copy keeps who, date, and the message', () {
    final message = ChatMessage.fromDatabase('n1', {
      'sender_id': 'EMP1',
      'sender_name': 'Vikrant',
      'text': 'Please review the cut',
      'at': 1000,
      'rev': 1000,
      'starred': true,
      'star_from_name': 'Riya',
      'star_at': 1000,
      'star_room': 'general',
      'star_message': 'a',
    }, roomId: notesRoomId('EMP1'));
    expect(message, isNotNull);
    expect(message!.starred, isTrue);
    expect(message.starFromName, 'Riya');
    expect(message.starBody, 'Please review the cut');
  });

  testWidgets('star saves a message and My Notes shows who, date, and text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final desk = _StarDesk()
      ..openId = 'general'
      ..opened = const ChatRoom(
        id: 'general',
        kind: ChatKind.channel,
        name: 'general',
      );
    desk.log.upsert(
      ChatMessage(
        id: 'a',
        roomId: 'general',
        senderId: 'EMP2',
        senderName: 'Riya',
        text: 'Please review the cut',
        at: 1000,
        rev: 1000,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatView(desk: desk)),
      ),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('a'))));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Star'), findsOneWidget);

    await desk.openRoom(desk.notesRoom);
    desk.log.upsert(_starred());
    desk.notifyListeners();
    await tester.pump();
    expect(find.byType(StarredNote), findsOneWidget);
    expect(find.text('Riya'), findsOneWidget);
    expect(find.text('Please review the cut'), findsOneWidget);
    expect(find.textContaining('DEC'), findsOneWidget);
    expect(find.text('Reply in thread'), findsNothing);
    expect(find.byTooltip('Star'), findsNothing);

    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('n1'))));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Unstar'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsOneWidget);
    expect(find.byTooltip('Edit'), findsNothing);
    expect(find.byTooltip('Check'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
