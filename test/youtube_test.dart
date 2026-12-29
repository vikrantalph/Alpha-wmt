import 'package:alpha_wmt/data/music/music_controller.dart';
import 'package:alpha_wmt/data/youtube/youtube_controller.dart';
import 'package:alpha_wmt/domain/models/youtube.dart';
import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:alpha_wmt/ui/features/tools/tools_view.dart';
import 'package:alpha_wmt/ui/features/tools/youtube_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'youtube_fakes.dart';

void main() {
  test('reads YouTube ids from common links', () {
    expect(youtubeId('dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(
      youtubeId('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
      'dQw4w9WgXcQ',
    );
    expect(youtubeId('https://youtu.be/dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(
      youtubeId('https://www.youtube.com/shorts/dQw4w9WgXcQ'),
      'dQw4w9WgXcQ',
    );
    expect(
      youtubeId('https://www.youtube.com/embed/dQw4w9WgXcQ'),
      'dQw4w9WgXcQ',
    );
    expect(youtubeId('https://example.com/watch?v=dQw4w9WgXcQ'), isNull);
    expect(youtubeId('not a link'), isNull);
  });

  test('the player page identifies this app, not YouTube', () {
    final html = youtubePlayerHtml(
      videoId: 'dQw4w9WgXcQ',
      playing: true,
      startMs: 0,
      controls: false,
    );
    expect(html, contains(youtubePlayerOrigin));
    expect(html, contains('https://www.youtube.com/iframe_api'));
    expect(html, contains('controls: 0'));
    expect(html, isNot(contains("origin: 'https://www.youtube.com'")));
  });

  test(
    'a saved link can be played, and only the adder or admin can remove it',
    () async {
      final backend = FakeYoutubeBackend();
      YoutubeController user(String id) =>
          YoutubeController(meId: id, myName: id, backend: () => backend)
            ..start();
      Future<void> settle() => Future<void>.delayed(Duration.zero);

      final owner = user('A');
      final other = user('B');
      await settle();
      final video = await owner.addLink(
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      );
      await settle();
      expect(video!.title, 'Video dQw4w9WgXcQ');
      expect(backend.videos, hasLength(1));
      await owner.play(video.id);
      expect(owner.current?.videoId, 'dQw4w9WgXcQ');
      final second = await owner.addLink('https://youtu.be/oHg5SJYRHA0');
      await settle();
      await owner.play(second!.id);
      await owner.next();
      expect(owner.current?.id, video.id);
      expect(owner.playing, isTrue);
      owner.duration = const Duration(seconds: 200);
      await owner.seek(const Duration(seconds: 30));
      expect(owner.position.value, const Duration(seconds: 30));
      expect(owner.seekEpoch, 1);
      owner.playerOpened();
      owner.onPlayer(
        const YoutubeEvent(type: 'state', state: 1, time: 42, duration: 200),
      );
      owner.playerClosed();
      owner.onPlayer(const YoutubeEvent(type: 'state', state: 2, time: 0));
      expect(owner.playing, isTrue);
      expect(owner.position.value, const Duration(seconds: 42));
      owner.playerOpened();

      await other.deleteVideo(video);
      expect(backend.videos, hasLength(2));
      await owner.deleteVideo(video);
      await owner.deleteVideo(second);
      await settle();
      expect(backend.videos, isEmpty);

      owner.dispose();
      other.dispose();
    },
  );

  test('the host picks the video for the room', () async {
    final backend = FakeYoutubeBackend();
    YoutubeController user(String id) =>
        YoutubeController(meId: id, myName: id, backend: () => backend)
          ..start();
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    final host = user('A');
    final guest = user('B');
    await settle();
    final video = await host.addLink('https://youtu.be/dQw4w9WgXcQ');
    await settle();
    await host.createRoom('Watch');
    await settle();
    await guest.joinRoom('r');
    await settle();
    await host.play(video!.id);
    await settle();
    expect(guest.current?.id, video.id);
    expect(guest.playing, isTrue);
    await guest.play(video.id);
    expect(backend.rooms['r']!['playback'], isNotNull);
    await guest.toggle();
    expect(guest.playing, isTrue);
    await guest.leaveRoom();
    await settle();
    await host.leaveRoom();
    await settle();
    expect(host.inRoom, isFalse);
    expect(backend.rooms, isEmpty);

    host.dispose();
    guest.dispose();
  });

  testWidgets('tools can open videos and save a link', (tester) async {
    tester.view.physicalSize = const Size(980, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final backend = FakeYoutubeBackend();
    final music = MusicController(meId: 'A', myName: 'Asha');
    final videos = YoutubeController(
      meId: 'A',
      myName: 'Asha',
      backend: () => backend,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAlphaTheme(),
        home: Scaffold(
          body: ToolsView(music: music, videos: videos, isAdmin: false),
        ),
      ),
    );
    await tester.tap(find.text('Watch videos together'));
    await tester.pumpAndSettle();
    expect(find.text('Add video'), findsWidgets);
    await tester.tap(find.text('Add video').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
    );
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(backend.videos.values.single.title, 'Video dQw4w9WgXcQ');
    expect(find.text('Video dQw4w9WgXcQ'), findsWidgets);
    expect(find.byTooltip('Remove video'), findsOneWidget);

    await tester.tap(find.text('Rooms'));
    await tester.pump();
    await tester.tap(find.text('Create room'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Video dQw4w9WgXcQ').last);
    await tester.pumpAndSettle();
    expect(find.text('Leave'), findsOneWidget);
    expect(find.byTooltip('Remove video'), findsNothing);
    expect(find.byTooltip('More'), findsNothing);
    expect(find.byTooltip('Previous'), findsNothing);
    expect(find.byTooltip('Next'), findsNothing);
    expect(find.byTooltip('Pause'), findsNothing);
    expect(find.byTooltip('Play'), findsNothing);
    expect(find.byTooltip('Drag to seek'), findsOneWidget);
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(videos.inRoom, isFalse);
    expect(find.text('Leave'), findsNothing);
    expect(backend.rooms, isEmpty);

    await tester.pumpWidget(const SizedBox());
    music.dispose();
    videos.dispose();
    await tester.pump();
  });
}
