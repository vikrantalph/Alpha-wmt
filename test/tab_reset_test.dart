import 'dart:io';

import 'package:alpha_wmt/data/ai/alpha_ai_store.dart';
import 'package:alpha_wmt/data/chat/chat_directory.dart';
import 'package:alpha_wmt/domain/models/chat.dart';
import 'package:alpha_wmt/domain/models/workforce.dart';
import 'package:alpha_wmt/ui/core/session_scope.dart';
import 'package:alpha_wmt/ui/features/ai/alpha_ai_view.dart';
import 'package:alpha_wmt/ui/session/session_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const room = ChatRoom(id: 'general', kind: ChatKind.channel, name: 'general');

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('leaving the chat tab closes the open room', () async {
    final chat = ChatDirectory(meId: 'EMP1', meName: 'Vikrant');
    final session = SessionController()..chat = chat;
    session.selectTab(StudioTab.chat);
    chat
      ..openId = room.id
      ..opened = room
      ..threadId = 'm1';

    session.selectTab(StudioTab.chat);
    expect(chat.openId, room.id);

    session.selectTab(StudioTab.rating);
    session.selectTab(StudioTab.chat);
    expect(chat.openId, isNull);
    expect(chat.opened, isNull);
    expect(chat.threadId, isNull);

    final opening = chat.openRoom(room);
    session.selectTab(StudioTab.rating);
    await opening;
    expect(chat.openId, isNull);
  });

  testWidgets('Alpha AI opens fresh and sends on Enter', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('alpha_ai');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    await tester.runAsync(
      () => AlphaAiStore.save('', [
        AlphaAiChat(id: 'a', title: 'Saved plan', createdAt: 1, updatedAt: 1),
      ]),
    );
    final session = SessionController();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      SessionScope(
        controller: session,
        child: const MaterialApp(home: Scaffold(body: AlphaAiView())),
      ),
    );
    await tester.runAsync(() => AlphaAiStore.load(''));
    await tester.pump();
    expect(find.text('Saved plan'), findsOneWidget);
    expect(find.text('Ask Alpha AI'), findsOneWidget);

    await tester.tap(find.text('Saved plan'));
    await tester.pump();
    expect(find.text('Saved plan'), findsNWidgets(2));

    final input = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == 'Ask Alpha AI…',
    );
    final field = tester.widget<TextField>(input).controller!;
    await tester.enterText(input, 'hello');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(field.text, 'hello\n');

    await tester.runAsync(() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(field.text, isEmpty);
    expect(find.textContaining('hello', findRichText: true), findsWidgets);
  });
}
