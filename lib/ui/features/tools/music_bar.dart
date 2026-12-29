import 'package:material_ui/material_ui.dart';

import '../../../data/music/music_controller.dart';
import '../../../domain/models/music.dart';
import '../../core/alpha_theme.dart';
import 'sound_wave.dart';
import 'tools_widgets.dart';

/// The player shown at the bottom of every tab while music is on.
class MusicBar extends StatelessWidget {
  const MusicBar({super.key, required this.music, required this.onOpen});

  final MusicController music;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: music,
      builder: (context, _) {
        if (!music.active) return const SizedBox.shrink();
        final song = music.current;
        final room = music.room;
        final control = music.canControl && song != null;
        final detail = [
          if (music.inRoom)
            '${room?.name ?? 'Room'} · ${music.isHost ? 'You are hosting' : 'Listening'}',
          if (song != null && song.artist.isNotEmpty) song.artist,
          if (!music.inRoom && music.fromCache) 'Saved on this computer',
        ].join(' · ');
        return Material(
          color: const Color(0xFF111111),
          child: Container(
            height: 72,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AlphaColors.line)),
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: InkWell(
                    onTap: onOpen,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: AlphaColors.line,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: song == null
                                ? const Icon(Icons.groups, size: 22)
                                : Center(
                                    child: SoundWave(
                                      playing: music.playing && !music.loading,
                                      level: music.volume,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  song?.title ??
                                      (music.isHost
                                          ? 'Nothing playing yet'
                                          : 'Waiting for the host'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AlphaType.body(
                                    14,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                                if (detail.isNotEmpty)
                                  Text(
                                    detail,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AlphaType.body(
                                      12,
                                      color: AlphaColors.mute,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (!music.inRoom)
                  _icon(
                    Icons.shuffle,
                    music.shuffle ? 'Shuffle on' : 'Shuffle off',
                    music.toggleShuffle,
                    dim: !music.shuffle,
                  ),
                if (music.canControl)
                  _icon(
                    Icons.skip_previous,
                    'Previous',
                    control ? music.previous : null,
                  ),
                SizedBox(
                  width: 44,
                  height: 44,
                  child: music.loading
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AlphaColors.white,
                          ),
                        )
                      : !music.canControl
                      ? Tooltip(
                          message: 'The host controls playback',
                          child: Icon(
                            music.playing
                                ? Icons.headphones
                                : Icons.pause_circle_outline,
                            color: AlphaColors.mist,
                          ),
                        )
                      : ToolPlayButton(
                          tooltip: music.playing ? 'Pause' : 'Play',
                          onTap: control ? music.toggle : null,
                          icon: music.playing ? Icons.pause : Icons.play_arrow,
                        ),
                ),
                if (music.canControl)
                  _icon(Icons.skip_next, 'Next', control ? music.next : null),
                if (!music.inRoom)
                  _icon(
                    music.repeat == MusicRepeat.one
                        ? Icons.repeat_one
                        : Icons.repeat,
                    switch (music.repeat) {
                      MusicRepeat.off => 'Repeat off',
                      MusicRepeat.all => 'Repeat all',
                      MusicRepeat.one => 'Repeat one',
                    },
                    music.cycleRepeat,
                    dim: music.repeat == MusicRepeat.off,
                  ),
                const SizedBox(width: 12),
                Expanded(flex: 4, child: _Seek(music: music)),
                const SizedBox(width: 12),
                _icon(
                  music.volume == 0 ? Icons.volume_off : Icons.volume_up,
                  music.volume == 0 ? 'Unmute' : 'Mute',
                  () => music.setVolume(music.volume == 0 ? 0.8 : 0),
                ),
                SizedBox(
                  width: 100,
                  child: _slider(music.volume, music.setVolume),
                ),
                _icon(
                  music.inRoom ? Icons.logout : Icons.close,
                  music.inRoom ? 'Leave room' : 'Stop',
                  music.stop,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _icon(
    IconData icon,
    String tip,
    VoidCallback? onTap, {
    bool dim = false,
  }) => IconButton(
    tooltip: tip,
    visualDensity: VisualDensity.compact,
    onPressed: onTap,
    icon: Icon(
      icon,
      size: 20,
      color: dim || onTap == null ? AlphaColors.mute : AlphaColors.white,
    ),
  );
}

Widget _slider(
  double value,
  ValueChanged<double>? onChanged, {
  ValueChanged<double>? onEnd,
}) => _Track(value: value.clamp(0, 1), onChanged: onChanged, onEnd: onEnd);

/// A plain slider. The Material slider's overlay can break semantics here.
class _Track extends StatefulWidget {
  const _Track({required this.value, this.onChanged, this.onEnd});

  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onEnd;

  @override
  State<_Track> createState() => _TrackState();
}

class _TrackState extends State<_Track> {
  double _last = 0;

  void _step(double by) {
    final next = (widget.value + by).clamp(0.0, 1.0);
    widget.onChanged!(next);
    widget.onEnd?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final color = enabled ? AlphaColors.white : AlphaColors.mist;
    return Semantics(
      slider: true,
      enabled: enabled,
      value: '${(widget.value * 100).round()}%',
      increasedValue: enabled
          ? '${((widget.value + 0.1).clamp(0, 1) * 100).round()}%'
          : null,
      decreasedValue: enabled
          ? '${((widget.value - 0.1).clamp(0, 1) * 100).round()}%'
          : null,
      onIncrease: enabled ? () => _step(0.1) : null,
      onDecrease: enabled ? () => _step(-0.1) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: LayoutBuilder(
          builder: (context, box) {
            void move(double x) {
              _last = (x / box.maxWidth).clamp(0.0, 1.0);
              widget.onChanged!(_last);
            }

            void end() => widget.onEnd?.call(_last);
            return MouseRegion(
              cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapUp: enabled
                    ? (d) {
                        move(d.localPosition.dx);
                        end();
                      }
                    : null,
                onHorizontalDragStart: enabled
                    ? (d) => move(d.localPosition.dx)
                    : null,
                onHorizontalDragUpdate: enabled
                    ? (d) => move(d.localPosition.dx)
                    : null,
                onHorizontalDragEnd: enabled ? (_) => end() : null,
                child: SizedBox(
                  height: 28,
                  width: box.maxWidth,
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    clipBehavior: Clip.none,
                    children: [
                      Container(height: 3, color: AlphaColors.ghost),
                      Container(
                        height: 3,
                        width: box.maxWidth * widget.value,
                        color: color,
                      ),
                      Positioned(
                        left: box.maxWidth * widget.value - 6,
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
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
      ),
    );
  }
}

class _Seek extends StatefulWidget {
  const _Seek({required this.music});

  final MusicController music;

  @override
  State<_Seek> createState() => _SeekState();
}

class _SeekState extends State<_Seek> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final music = widget.music;
    final total = music.duration.inMilliseconds;
    final enabled = music.canControl && !music.loading && total > 0;
    final style = AlphaType.body(11, color: AlphaColors.mute);
    return ValueListenableBuilder<Duration>(
      valueListenable: music.position,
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
              child: music.canControl
                  ? _slider(
                      value,
                      enabled ? (v) => setState(() => _drag = v) : null,
                      onEnd: (v) {
                        music.seek(Duration(milliseconds: (v * total).round()));
                        setState(() => _drag = null);
                      },
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: LinearProgressIndicator(
                        value: value.clamp(0, 1),
                        minHeight: 3,
                        color: AlphaColors.mist,
                        backgroundColor: AlphaColors.ghost,
                        semanticsLabel: 'Song progress',
                      ),
                    ),
            ),
            Text(musicTime(music.duration), style: style),
          ],
        );
      },
    );
  }
}
