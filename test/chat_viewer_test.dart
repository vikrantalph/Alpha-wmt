import 'package:alpha_wmt/app_const.dart';
import 'package:alpha_wmt/data/chat/chat_directory.dart';
import 'package:alpha_wmt/data/firestore/office_directory.dart';
import 'package:alpha_wmt/data/notifications/studio_alerts.dart';
import 'package:alpha_wmt/domain/models/chat.dart';
import 'package:alpha_wmt/ui/features/chat/chat_message.dart';
import 'package:alpha_wmt/ui/features/chat/chat_view.dart';
import 'package:alpha_wmt/ui/features/chat/chat_viewer.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _room = ChatRoom(
  id: 'dm1',
  kind: ChatKind.direct,
  name: 'Riya',
  peerId: 'EMP2',
  lastRev: 10,
  lastSender: 'EMP2',
);

const _message = ChatMessage(
  id: 'm1',
  roomId: 'dm1',
  senderId: 'EMP1',
  senderName: 'Vikrant',
  text: 'Hello there',
  at: 1000,
  rev: 1000,
  replyCount: 1,
  lastReplyAt: 2000,
  reactions: {
    '👍': {'EMP2'},
  },
);

const _reply = ChatMessage(
  id: 'm2',
  roomId: 'dm1',
  senderId: 'EMP2',
  senderName: 'Riya',
  text: 'Thread reply',
  at: 2000,
  rev: 2000,
  threadId: 'm1',
);

const _gone = ChatMessage(
  id: 'm3',
  roomId: 'dm1',
  senderId: 'EMP1',
  senderName: 'Vikrant',
  text: 'Removed text',
  at: 3000,
  rev: 3000,
  hiddenForEveryone: true,
);

const _oldGone = ChatMessage(
  id: 'm4',
  roomId: 'dm1',
  senderId: 'EMP1',
  senderName: 'Vikrant',
  text: 'Older removed text',
  at: 4000,
  rev: 4000,
  deleted: true,
);

class _FakeDesk extends ChatDirectory {
  _FakeDesk(String id, String name)
    : super(meId: id, meName: name, readOnly: true);

  bool disposed = false;

  @override
  Future<void> start() async => ready = true;

  @override
  List<ChatRoom> get directs => const [_room];

  @override
  Future<void> openRoom(ChatRoom room) async {
    openId = room.id;
    opened = room;
    log
      ..upsert(_message)
      ..upsert(_reply)
      ..upsert(_gone)
      ..upsert(_oldGone);
    notifyListeners();
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

OfficePerson _person(String id, String name) => OfficePerson(
  employeeId: id,
  name: name,
  blocked: false,
  deviceLocked: false,
);

void main() {
  setUp(() {
    AppConst.adminIds = const ['ADM1', 'ADM2'];
    AppConst.adminPassword = 'test-pass';
  });

  tearDown(() {
    AppConst.adminIds = const [];
    AppConst.adminPassword = '';
    StudioAlerts.chatReady = false;
  });

  test('a view-only desk changes nothing', () async {
    StudioAlerts.chatReady = true;
    final desk = ChatDirectory(meId: 'EMP1', meName: 'Vikrant', readOnly: true)
      ..openId = _room.id
      ..opened = _room;
    expect(desk.isUnread(_room), isFalse);
    expect(desk.hasNewReplies(_message), isFalse);
    await desk.sendText('hi');
    await desk.edit(_message, 'changed');
    await desk.react(_message, '👍');
    await desk.forward(_message, _room);
    await desk.deleteForMe(_message);
    await desk.deleteForEveryone(_message);
    await desk.sendFile(name: 'a.txt', path: 'pubspec.yaml');
    await desk.startDirect(employeeId: 'EMP3', name: 'Other');
    expect(await desk.createChannel(name: 'new'), isNotNull);
    expect(desk.error, isNull);
    expect(desk.isHidden(_message), isFalse);
    expect(desk.showsDeleted(_message), isFalse);
    for (final gone in [_gone, _oldGone]) {
      expect(desk.isHidden(gone), isFalse);
      expect(desk.showsDeleted(gone), isTrue);
    }
    final own = ChatDirectory(meId: 'EMP1', meName: 'Vikrant');
    expect(own.isHidden(_gone), isTrue);
    expect(own.showsDeleted(_gone), isFalse);
    expect(desk.openId, _room.id);
    desk.dispose();
    expect(StudioAlerts.chatReady, isTrue);
  });

  testWidgets('only admins get the View chats option', (tester) async {
    // Narrow enough for the sidebar to fill the window.
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final desk = ChatDirectory(meId: 'ADM1', meName: 'Admin');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatView(desk: desk)),
      ),
    );
    expect(find.text('View chats'), findsNothing);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatView(desk: desk, adminId: 'ADM1'),
        ),
      ),
    );
    expect(find.text('View chats'), findsOneWidget);
  });

  testWidgets(
    'admins pick a person, enter the password, and read their chats',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      _FakeDesk? desk;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => openChatViewer(
                context,
                adminId: 'ADM1',
                people: Future.value([
                  _person('ADM1', 'Admin'),
                  _person('ADM2', 'Second Admin'),
                  _person('EMP1', 'Vikrant'),
                ]),
                createDesk: (id, name) => desk = _FakeDesk(id, name),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Admin'), findsNothing);
      expect(find.text('Second Admin'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vikrant'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'nope');
      await tester.pump();
      await tester.tap(find.text('VIEW'));
      await tester.pumpAndSettle();
      expect(find.text('Wrong password.'), findsOneWidget);
      expect(desk, isNull);

      await tester.enterText(find.byType(TextField), 'test-pass');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(desk?.me, 'EMP1');
      expect(find.text("Vikrant's chats"), findsOneWidget);
      expect(find.byTooltip('New message'), findsNothing);

      await tester.tap(find.text('Riya'));
      await tester.pumpAndSettle();
      final text = find.textContaining('Hello there', findRichText: true);
      expect(text, findsWidgets);
      expect(find.text('Deleted'), findsNWidgets(2));
      expect(
        find.textContaining('Removed text', findRichText: true),
        findsWidgets,
      );
      expect(
        find.textContaining('Older removed text', findRichText: true),
        findsWidgets,
      );
      expect(find.byType(ChatComposer), findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('m1'))));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Open thread'), findsOneWidget);
      for (final tip in [
        'Add reaction',
        'Forward',
        'Edit',
        'Delete',
        'AI helper',
      ]) {
        expect(find.byTooltip(tip), findsNothing);
      }
      expect(find.byIcon(Icons.add_reaction_outlined), findsNothing);

      await tester.tap(find.text('1 reply'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Thread reply', findRichText: true),
        findsWidgets,
      );
      expect(find.byType(ChatComposer), findsNothing);

      await tester.tap(find.byTooltip('Back to my chats'));
      await tester.pumpAndSettle();
      expect(desk!.disposed, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
