import 'dart:io';

import 'package:alpha_wmt/data/chat/chat_directory.dart';
import 'package:alpha_wmt/domain/models/chat.dart';
import 'package:alpha_wmt/ui/features/chat/chat_clipboard.dart';
import 'package:alpha_wmt/ui/features/chat/chat_message.dart';
import 'package:alpha_wmt/ui/features/chat/chat_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _png = <int>[
  137,
  80,
  78,
  71,
  13,
  10,
  26,
  10,
  0,
  0,
  0,
  13,
  73,
  72,
  68,
  82,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  1,
  8,
  6,
  0,
  0,
  0,
  31,
  21,
  196,
  137,
  0,
  0,
  0,
  13,
  73,
  68,
  65,
  84,
  120,
  156,
  99,
  248,
  207,
  192,
  80,
  15,
  0,
  4,
  133,
  1,
  128,
  132,
  169,
  140,
  33,
  0,
  0,
  0,
  0,
  73,
  69,
  78,
  68,
  174,
  66,
  96,
  130,
];

ChatDirectory _desk() {
  final desk = ChatDirectory(meId: 'EMP1', meName: 'Vikrant')
    ..ready = true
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
      text: 'Please review this copy',
      at: 1000,
      rev: 1000,
    ),
  );
  return desk;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('desktop clipboard is only for Windows and macOS', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(chatDesktopClipboard, isFalse);
  });

  test('desktop clipboard is on for macOS', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(chatDesktopClipboard, isTrue);
  });

  test('reads a copied image from the clipboard', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final dir = Directory.systemTemp.createTempSync('chat_clip');
    addTearDown(() => dir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('pasteboard'), (
          call,
        ) async {
          if (call.method == 'files') return <String>[];
          if (call.method == 'image') return Uint8List.fromList(_png);
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('pasteboard'), null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
    });

    final files = await readChatClipboardFiles();
    expect(files, hasLength(1));
    expect(files.first.name, 'pasted-image.png');
    expect(files.first.size, _png.length);
    expect(File(files.first.path).existsSync(), isTrue);
  });

  testWidgets('inbox text can be selected on macOS', (tester) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatView(desk: _desk())),
      ),
    );
    expect(find.byType(SelectableText), findsWidgets);
    expect(find.text('Please review this copy'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('inbox text stays unselectable on a phone', (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatView(desk: _desk())),
      ),
    );
    expect(find.byType(SelectableText), findsNothing);
    expect(find.text('Please review this copy'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('paste attaches a clipboard image on macOS', (tester) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('chat_paste');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('pasteboard'),
      (call) async {
        if (call.method == 'files') return <String>[];
        if (call.method == 'image') return Uint8List.fromList(_png);
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('pasteboard'),
        null,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatView(desk: _desk())),
      ),
    );
    await tester.tap(find.byType(TextField).last);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('pasted-image.png'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('paste still inserts clipboard text', (tester) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('pasteboard'),
      (call) async {
        if (call.method == 'files') return <String>[];
        if (call.method == 'image') return null;
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('pasteboard'),
        null,
      );
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': 'copied note'};
        }
        return null;
      },
    );

    final draft = TextEditingController();
    addTearDown(draft.dispose);
    var pastes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatComposer(
            controller: draft,
            hint: 'Message',
            sending: false,
            onSend: () {},
            onPick: () {},
            onPasteClipboard: () async {
              pastes++;
              return false;
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(pastes, 1);
    expect(draft.text, 'copied note');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
