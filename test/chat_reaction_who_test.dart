import 'package:alpha_wmt/data/chat/chat_directory.dart';
import 'package:alpha_wmt/data/firestore/office_directory.dart';
import 'package:alpha_wmt/domain/models/chat.dart';
import 'package:alpha_wmt/ui/features/chat/chat_message.dart';
import 'package:alpha_wmt/ui/features/chat/chat_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ChannelDesk extends ChatDirectory {
  _ChannelDesk() : super(meId: 'EMP1', meName: 'Vikrant') {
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
  test('reaction names list other people, then you', () {
    expect(
      reactionWho(
        {'EMP2', 'EMP1', 'EMP3'},
        me: 'EMP1',
        names: const {'EMP2': 'Riya', 'EMP3': 'Noel George'},
      ),
      'Noel George, Riya, You',
    );
  });

  testWidgets('hovering a channel reaction shows who reacted', (tester) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    debugRememberChatPeople(const [
      OfficePerson(
        employeeId: 'EMP2',
        name: 'Riya',
        blocked: false,
        deviceLocked: false,
      ),
      OfficePerson(
        employeeId: 'EMP3',
        name: 'Noel George',
        blocked: false,
        deviceLocked: false,
      ),
    ]);
    final desk = _ChannelDesk()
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
        reactions: {
          '✅': {'EMP2', 'EMP3'},
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: ChatView(desk: desk))),
    );
    await tester.pump();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('✅')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byTooltip('Noel George, Riya'), findsOneWidget);
    expect(find.text('Noel George, Riya'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
