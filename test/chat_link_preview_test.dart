import 'package:alpha_wmt/data/chat/chat_directory.dart';
import 'package:alpha_wmt/data/chat/chat_link_preview.dart';
import 'package:alpha_wmt/domain/models/chat.dart';
import 'package:alpha_wmt/ui/features/chat/chat_message.dart';
import 'package:alpha_wmt/ui/features/chat/chat_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(() {
    ChatLinkPreviewDirectory.instance = ChatLinkPreviewDirectory();
  });

  test('reads links from a chat message', () {
    expect(
      chatLinksIn('See https://example.com/docs. and www.alphagency.com/a'),
      ['https://example.com/docs', 'https://www.alphagency.com/a'],
    );
  });

  test('reads title, description, and image from a page', () {
    const html = '''
      <html>
        <head>
          <title>Ignored title</title>
          <meta property="og:title" content="Studio handbook" />
          <meta property="og:description" content="How the team works." />
          <meta property="og:image" content="/cover.png" />
          <meta property="og:site_name" content="Alpha" />
        </head>
      </html>
    ''';
    final preview = parseChatLinkHtml(
      html,
      const ChatLinkPreview(
        url: 'https://example.com/handbook',
        host: 'example.com',
      ),
    );
    expect(preview.title, 'Studio handbook');
    expect(preview.description, 'How the team works.');
    expect(preview.imageUrl, 'https://example.com/cover.png');
    expect(preview.siteName, 'Alpha');
  });

  test('loads a preview from the page', () async {
    final directory = ChatLinkPreviewDirectory(
      client: MockClient((request) async {
        expect(request.url.host, 'example.com');
        return http.Response(
          '''
            <html><head>
              <meta property="og:title" content="Office notes" />
              <meta name="description" content="Today at the studio." />
            </head></html>
          ''',
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      }),
    );
    final preview = await directory.load('https://example.com/notes');
    expect(preview.title, 'Office notes');
    expect(preview.description, 'Today at the studio.');
    expect(preview.host, 'example.com');
  });

  testWidgets('a received chat link shows its preview', (tester) async {
    ChatLinkPreviewDirectory.instance = ChatLinkPreviewDirectory(
      client: MockClient((request) async {
        return http.Response(
          '''
            <html><head>
              <meta property="og:title" content="Call sheet" />
              <meta property="og:description" content="Friday shoot details." />
              <meta property="og:site_name" content="Studio" />
            </head></html>
          ''',
          200,
          headers: {'content-type': 'text/html'},
        );
      }),
    );
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
        text: 'Please read https://example.com/call-sheet',
        at: 1000,
        rev: 1000,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatView(desk: desk)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(ChatLinkPreviewCard), findsOneWidget);
    expect(find.text('Call sheet'), findsOneWidget);
    expect(find.text('Friday shoot details.'), findsOneWidget);
    expect(find.text('Studio'), findsOneWidget);
  });
}
