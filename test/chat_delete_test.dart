import 'package:alpha_wmt/data/chat/chat_directory.dart';
import 'package:alpha_wmt/domain/models/chat.dart';
import 'package:alpha_wmt/ui/features/chat/chat_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

ChatMessage _message(
  String id,
  String sender,
  int at, {
  String? by,
  bool edited = false,
}) => ChatMessage(
  id: id,
  roomId: 'general',
  senderId: sender,
  senderName: sender == 'EMP1' ? 'Vikrant' : 'Riya',
  text: 'secret $id',
  at: at,
  rev: at,
  edited: edited,
  hiddenForEveryone: by != null,
  deletedBy: by ?? '',
  deletedByName: by == null || by.isEmpty
      ? ''
      : by == 'EMP1'
      ? 'Vikrant'
      : 'Riya',
);

ChatDirectory _desk() {
  final desk = ChatDirectory(meId: 'EMP1', meName: 'Vikrant')
    ..ready = true
    ..openId = 'general'
    ..opened = const ChatRoom(
      id: 'general',
      kind: ChatKind.channel,
      name: 'general',
    );
  [
    _message('a', 'EMP1', 1000),
    _message('b', 'EMP2', 2000),
    _message('c', 'EMP1', 3000, by: 'EMP1'),
    _message('d', 'EMP2', 4000, by: 'EMP2'),
    _message('e', 'EMP2', 5000, by: ''),
    _message('f', 'EMP2', 6000),
    _message('g', 'EMP2', 7000, edited: true),
  ].forEach(desk.log.upsert);
  return desk;
}

void main() {
  test('only the sender can delete for everyone', () async {
    final desk = _desk();
    final theirs = desk.log.byId('b')!;
    expect(desk.canDeleteForEveryone(desk.log.byId('a')!), isTrue);
    expect(desk.canDeleteForEveryone(theirs), isFalse);
    await desk.deleteForEveryone(theirs);
    expect(desk.error, isNull);
    expect(desk.visibleTop.map((m) => m.id), ['a', 'b', 'f', 'g']);
    final saved = ChatMessage.fromJson(desk.log.byId('d')!.toJson())!;
    expect(desk.deletedNote(saved), 'This message was deleted by Riya');
  });

  testWidgets('deleted messages leave a note and others can only be hidden', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatView(desk: _desk())),
      ),
    );
    expect(find.byKey(const ValueKey('c')), findsNothing);
    expect(find.text('Edited'), findsOneWidget);
    expect(find.text('This message was deleted by Riya'), findsOneWidget);
    expect(find.text('This message was deleted'), findsOneWidget);
    expect(find.textContaining('secret d', findRichText: true), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    Future<void> hover(String id) async {
      await mouse.moveTo(tester.getCenter(find.byKey(ValueKey(id))));
      await tester.pumpAndSettle();
    }

    await hover('d');
    expect(find.byTooltip('Delete'), findsNothing);

    await hover('b');
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('DELETE FROM ME'), findsOneWidget);
    expect(find.text('DELETE FROM EVERYONE'), findsNothing);
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();

    await hover('a');
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('DELETE FROM EVERYONE'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
