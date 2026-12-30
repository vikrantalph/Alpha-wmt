import 'package:material_ui/material_ui.dart';

import '../../../data/music/music_controller.dart';
import '../../../data/youtube/youtube_controller.dart';
import '../../../domain/models/music.dart';
import '../../../domain/models/youtube.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import 'tools_widgets.dart';
import 'youtube_player.dart';

class YoutubeView extends StatefulWidget {
  const YoutubeView({
    super.key,
    required this.videos,
    required this.music,
    required this.isAdmin,
    required this.onBack,
  });

  final YoutubeController videos;
  final MusicController music;
  final bool isAdmin;
  final VoidCallback onBack;

  @override
  State<YoutubeView> createState() => _YoutubeViewState();
}

class _YoutubeViewState extends State<YoutubeView> with ReloadOnRefresh {
  final _search = TextEditingController();
  bool _busy = false;

  YoutubeController get videos => widget.videos;

  @override
  Future<void> reloadView() async {
    videos.start();
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    videos.start();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _hushMusic() async {
    if (widget.music.playing && widget.music.canControl) {
      await widget.music.toggle();
    }
  }

  Future<void> _add() async {
    final link = await askToolName(
      context,
      title: 'Add video',
      hint: 'YouTube link',
      action: 'Add',
      maxLength: 200,
    );
    if (link == null || !mounted) return;
    final video = await videos.addLink(link);
    if (video == null || !mounted) return;
    await _hushMusic();
    await videos.play(video.id);
  }

  Future<void> _play(YoutubeVideo video) async {
    if (!videos.canControl) return;
    await _hushMusic();
    if (videos.current?.id == video.id) {
      await videos.toggle();
      return;
    }
    await videos.play(video.id);
  }

  Future<void> _remove(YoutubeVideo video) async {
    final yes = await confirmTool(
      context,
      title: 'Remove video?',
      text: '“${video.title}” will be removed for everyone.',
      action: 'Remove',
    );
    if (yes) await videos.deleteVideo(video, isAdmin: widget.isAdmin);
  }

  Future<void> _enter(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    await action();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _createRoom() async {
    final first = videos.myName.trim().split(' ').first;
    final name = await askToolName(
      context,
      title: 'Create room',
      hint: 'Room name',
      action: 'Create',
      initial: first.isEmpty ? '' : '$first’s room',
    );
    if (name != null && mounted) await _enter(() => videos.createRoom(name));
  }

  @override
  Widget build(BuildContext context) {
    final room = videos.room;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToolHeader(
          title: 'Watch videos together',
          subtitle: !videos.inRoom
              ? 'Add a YouTube link and play it.'
              : videos.isHost
              ? 'You are hosting ${room?.name ?? 'a room'}. Videos you play go to everyone there.'
              : 'Watching in ${room?.name ?? 'a room'}. The host picks the videos.',
          onBack: widget.onBack,
          actions: [
            if (videos.inRoom) ...[
              if (videos.isHost) ...[
                ToolButton(
                  label: 'Close room',
                  primary: false,
                  onTap: () async {
                    final yes = await confirmTool(
                      context,
                      title: 'Close room?',
                      text: 'The video will stop for everyone in this room.',
                      action: 'Close room',
                    );
                    if (yes) await videos.closeRoom();
                  },
                ),
              ],
              ToolButton(
                label: 'Leave',
                icon: Icons.logout,
                primary: false,
                onTap: videos.leaveRoom,
              ),
            ],
            ToolButton(label: 'Add video', icon: Icons.add, onTap: _add),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            for (final (i, label) in [
              'Library',
              'Rooms${videos.rooms.isEmpty ? '' : ' · ${videos.rooms.length}'}',
            ].indexed) ...[
              ToolButton(
                label: label,
                primary: videos.videoTab == i,
                onTap: () => videos.showTab(i),
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
        if (videos.error != null)
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.only(left: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AlphaColors.warning),
            ),
            child: Row(
              children: [
                Expanded(child: Text(videos.error!, style: AlphaType.body(13))),
                IconButton(
                  tooltip: 'Dismiss',
                  onPressed: videos.clearError,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        if (videos.current != null) ...[_stage(), const SizedBox(height: 16)],
        Expanded(
          child: !videos.loaded
              ? const Center(
                  child: CircularProgressIndicator(color: AlphaColors.white),
                )
              : videos.videoTab == 1
              ? room == null
                    ? _rooms()
                    : _room(room)
              : _library(),
        ),
      ],
    );
  }

  Widget _stage() {
    final video = videos.current!;
    final room = videos.room;
    final at = videos.inRoom
        ? room?.playback.positionAt(videos.now) ?? 0
        : videos.position.value.inMilliseconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 280,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: YoutubePlayer(
              key: ValueKey('${video.videoId}-${videos.playerEpoch}'),
              videoId: video.videoId,
              playing: videos.playing,
              positionMs: at,
              controls: false,
              sync: videos.inRoom,
              seekEpoch: videos.seekEpoch,
              onEvent: videos.onPlayer,
              onOpened: videos.playerOpened,
              onClosed: videos.playerClosed,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _VideoSeek(videos: videos),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AlphaType.body(16, weight: FontWeight.w700),
                  ),
                  Text(
                    [
                      if (video.channel.isNotEmpty) video.channel,
                      if (videos.inRoom && !videos.isHost) 'Following the host',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AlphaType.body(12, color: AlphaColors.mute),
                  ),
                ],
              ),
            ),
            if (!videos.inRoom)
              ToolButton(label: 'Close', primary: false, onTap: videos.stop),
          ],
        ),
      ],
    );
  }

  Widget _library() {
    if (videos.videos.isEmpty) {
      return ToolEmpty(
        icon: Icons.ondemand_video_outlined,
        text: 'No videos yet. Paste a YouTube link for everyone.',
        action: ToolButton(label: 'Add video', icon: Icons.add, onTap: _add),
      );
    }
    final shown = [
      for (final video in videos.videos)
        if (video.matches(_search.text.trim())) video,
    ];
    return Column(
      children: [
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          style: AlphaType.body(14),
          decoration: const InputDecoration(
            hintText: 'Search videos, channels, or who added',
            prefixIcon: Icon(Icons.search, size: 20),
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: shown.isEmpty
              ? const ToolEmpty(
                  icon: Icons.search_off,
                  text: 'No videos match your search.',
                )
              : ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (context, i) => _videoRow(shown[i]),
                ),
        ),
      ],
    );
  }

  Widget _videoRow(YoutubeVideo video) {
    final on = videos.current?.id == video.id;
    final canRemove = videos.canRemove(video, isAdmin: widget.isAdmin);
    final detail = [
      if (video.channel.isNotEmpty) video.channel,
      if (video.adderName.isNotEmpty) 'Added by ${video.adderName}',
    ].join(' · ');
    return Material(
      color: on ? const Color(0xFF1A1A1A) : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: videos.canControl ? () => _play(video) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(
                  video.thumb,
                  width: 88,
                  height: 50,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    width: 88,
                    height: 50,
                    color: AlphaColors.line,
                    child: const Icon(Icons.ondemand_video, size: 22),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      video.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(14, weight: FontWeight.w700),
                    ),
                    if (detail.isNotEmpty)
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(12, color: AlphaColors.mute),
                      ),
                  ],
                ),
              ),
              if (canRemove && !videos.inRoom)
                IconButton(
                  tooltip: 'Remove video',
                  onPressed: () => _remove(video),
                  icon: const Icon(Icons.delete_outline, size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rooms() {
    final rooms = videos.rooms;
    final create = ToolButton(
      label: 'Create room',
      icon: Icons.add,
      onTap: _busy ? null : _createRoom,
    );
    if (rooms.isEmpty) {
      return ToolEmpty(
        icon: Icons.groups_outlined,
        text: 'No rooms are open. Create one and anyone can join.',
        action: create,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        create,
        const SizedBox(height: 14),
        Expanded(
          child: ListView.separated(
            itemCount: rooms.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, i) {
              final room = rooms[i];
              final now = videos.now;
              final host = room.member(room.hostAt(now) ?? '')?.name ?? '';
              final state = room.playback;
              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AlphaColors.panel,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AlphaColors.line),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.ondemand_video, color: AlphaColors.mist),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            room.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AlphaType.body(16, weight: FontWeight.w700),
                          ),
                          Text(
                            [
                              if (host.isNotEmpty) 'Hosted by $host',
                              '${room.active(now).length} watching',
                              state.title.isEmpty
                                  ? 'Nothing playing yet'
                                  : state.title,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AlphaType.body(12, color: AlphaColors.mute),
                          ),
                        ],
                      ),
                    ),
                    ToolButton(
                      label: 'Join',
                      onTap: _busy
                          ? null
                          : () => _enter(() => videos.joinRoom(room.id)),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _room(MusicRoom room) {
    final members = room.active(videos.now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(room.name, style: AlphaType.body(18, weight: FontWeight.w700)),
        const SizedBox(height: 12),
        Text(
          'WATCHING · ${members.length}',
          style: AlphaType.mark(11, color: AlphaColors.mute, tracking: 1.4),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final member in members)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Chip(
                    label: Text(
                      member.id == room.hostId
                          ? '${member.name} · HOST'
                          : member.name,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(child: _library()),
      ],
    );
  }
}

class _VideoSeek extends StatefulWidget {
  const _VideoSeek({required this.videos});

  final YoutubeController videos;

  @override
  State<_VideoSeek> createState() => _VideoSeekState();
}

class _VideoSeekState extends State<_VideoSeek> {
  double? _drag;

  YoutubeController get videos => widget.videos;

  @override
  Widget build(BuildContext context) {
    final total = videos.duration.inMilliseconds;
    final enabled = videos.canControl && total > 0;
    final style = AlphaType.body(11, color: AlphaColors.mute);
    return ValueListenableBuilder<Duration>(
      valueListenable: videos.position,
      builder: (context, position, _) {
        final value =
            _drag ?? (total > 0 ? position.inMilliseconds / total : 0.0);
        final shown = _drag == null
            ? position
            : Duration(milliseconds: (value * total).round());
        return Row(
          children: [
            Text(musicTime(shown), style: style),
            Expanded(
              child: Tooltip(
                message: 'Drag to seek',
                child: _VideoSeekBar(
                  value: value.clamp(0.0, 1.0),
                  enabled: enabled,
                  onChanged: enabled ? (v) => setState(() => _drag = v) : null,
                  onEnd: enabled
                      ? (v) {
                          videos.seek(
                            Duration(milliseconds: (v * total).round()),
                          );
                          setState(() => _drag = null);
                        }
                      : null,
                ),
              ),
            ),
            Text(musicTime(videos.duration), style: style),
          ],
        );
      },
    );
  }
}

class _VideoSeekBar extends StatelessWidget {
  const _VideoSeekBar({
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.onEnd,
  });

  final double value;
  final bool enabled;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onEnd;

  @override
  Widget build(BuildContext context) {
    final color = enabled ? AlphaColors.white : AlphaColors.mist;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: LayoutBuilder(
        builder: (context, box) {
          var last = value;
          void move(double x) {
            last = (x / box.maxWidth).clamp(0.0, 1.0);
            onChanged!(last);
          }

          return MouseRegion(
            cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: enabled
                  ? (d) {
                      move(d.localPosition.dx);
                      onEnd!(last);
                    }
                  : null,
              onHorizontalDragStart: enabled
                  ? (d) => move(d.localPosition.dx)
                  : null,
              onHorizontalDragUpdate: enabled
                  ? (d) => move(d.localPosition.dx)
                  : null,
              onHorizontalDragEnd: enabled ? (_) => onEnd!(last) : null,
              child: SizedBox(
                height: 28,
                width: box.maxWidth,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  clipBehavior: Clip.none,
                  children: [
                    Container(height: 4, color: AlphaColors.ghost),
                    Container(
                      height: 4,
                      width: box.maxWidth * value,
                      color: color,
                    ),
                    Positioned(
                      left: (box.maxWidth * value - 9).clamp(
                        0.0,
                        box.maxWidth - 18,
                      ),
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AlphaColors.white,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
