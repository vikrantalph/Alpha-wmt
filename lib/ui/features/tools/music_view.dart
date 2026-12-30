import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/music/music_controller.dart';
import '../../../domain/models/music.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import 'sound_wave.dart';
import 'tools_widgets.dart';

class MusicView extends StatefulWidget {
  const MusicView({
    super.key,
    required this.music,
    required this.isAdmin,
    required this.onBack,
  });

  final MusicController music;
  final bool isAdmin;
  final VoidCallback onBack;

  @override
  State<MusicView> createState() => _MusicViewState();
}

class _MusicViewState extends State<MusicView> with ReloadOnRefresh {
  final _search = TextEditingController();
  String? _playlistId;
  bool _busy = false;
  bool _showQueue = false;

  MusicController get music => widget.music;

  @override
  Future<void> reloadView() async {
    music.start();
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    music.start();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<String> _ids(List<Song> songs) => [for (final s in songs) s.id];

  @override
  Widget build(BuildContext context) {
    final room = music.room;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToolHeader(
          title: 'Play songs together',
          subtitle: !music.inRoom
              ? 'Listening on your own.'
              : music.isHost
              ? 'You are hosting ${room?.name ?? 'a room'}. Songs you play go to everyone there.'
              : 'Listening in ${room?.name ?? 'a room'}. The host picks the songs.',
          onBack: widget.onBack,
          actions: [
            ListenableBuilder(
              listenable: music.cache,
              builder: (context, _) => Tooltip(
                message: 'Songs saved on this computer. Older ones are removed automatically when the cache is full.',
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  decoration: const ShapeDecoration(
                    shape: StadiumBorder(
                      side: BorderSide(color: AlphaColors.line),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.download_done,
                        size: 16,
                        color: AlphaColors.mute,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Cache ${(music.cache.bytes / 1048576).toStringAsFixed(0)} MB',
                        style: AlphaType.body(13, color: AlphaColors.mist),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            ToolButton(
              label: 'Upload song',
              icon: Icons.upload,
              onTap: _upload,
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            for (final (i, label) in [
              'Library',
              'Playlists',
              'Rooms${music.rooms.isEmpty ? '' : ' · ${music.rooms.length}'}',
            ].indexed) ...[
              ToolButton(
                label: label,
                primary: music.musicTab == i,
                onTap: () {
                  _playlistId = null;
                  music.showTab(i);
                },
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
        if (music.error != null)
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.only(left: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AlphaColors.warning),
            ),
            child: Row(
              children: [
                Expanded(child: Text(music.error!, style: AlphaType.body(13))),
                IconButton(
                  tooltip: 'Dismiss',
                  onPressed: music.clearError,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        Expanded(
          child: !music.loaded
              ? const Center(
                  child: CircularProgressIndicator(color: AlphaColors.white),
                )
              : switch (music.musicTab) {
                  1 => _playlists(),
                  2 => room == null ? _rooms() : _room(room),
                  _ => _library(),
                },
        ),
      ],
    );
  }

  // Library.

  Widget _library() {
    if (music.songs.isEmpty) {
      return ToolEmpty(
        icon: Icons.library_music_outlined,
        text: 'No songs yet. Upload an MP3, M4A, or WAV file for everyone.',
        action: ToolButton(
          label: 'Upload song',
          icon: Icons.upload,
          onTap: _upload,
        ),
      );
    }
    final songs = [
      for (final song in music.songs)
        if (song.matches(_search.text.trim())) song,
    ];
    final ids = _ids(songs);
    return Column(
      children: [
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          style: AlphaType.body(14),
          decoration: InputDecoration(
            hintText: music.musicTab == 2
                ? 'Search songs'
                : 'Search songs, artists, or who uploaded',
            prefixIcon: const Icon(Icons.search, size: 20),
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: songs.isEmpty
              ? const ToolEmpty(
                  icon: Icons.search_off,
                  text: 'No songs match your search.',
                )
              : ListView.builder(
                  itemCount: songs.length,
                  itemBuilder: (context, i) => _songRow(songs[i], ids),
                ),
        ),
      ],
    );
  }

  Widget _songRow(Song song, List<String> list, {Playlist? playlist}) {
    final on = music.current?.id == song.id;
    final canRemove = music.canRemove(song, isAdmin: widget.isAdmin);
    final detail = [
      if (song.artist.isNotEmpty) song.artist,
      if (song.uploaderName.isNotEmpty) 'Added by ${song.uploaderName}',
    ].join(' · ');
    return Material(
      key: ValueKey(song.id),
      color: on ? const Color(0xFF1A1A1A) : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: !music.canControl
            ? null
            : () => on ? music.toggle() : music.play(song.id, list),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: on ? AlphaColors.white : AlphaColors.line,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: on && music.playing && !music.loading
                    ? const Center(
                        child: SoundWave(
                          playing: true,
                          width: 22,
                          height: 20,
                          bars: 4,
                          color: AlphaColors.black,
                        ),
                      )
                    : Icon(
                        music.canControl ? Icons.play_arrow : Icons.music_note,
                        color: on ? AlphaColors.black : AlphaColors.white,
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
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
              ListenableBuilder(
                listenable: music.cache,
                builder: (context, _) => music.cache.has(song)
                    ? const Padding(
                        padding: EdgeInsets.only(right: 12),
                        child: Tooltip(
                          message: 'Saved on this computer',
                          child: Icon(
                            Icons.download_done,
                            size: 16,
                            color: AlphaColors.online,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              if (song.durationMs > 0)
                Text(
                  musicTime(song.duration),
                  style: AlphaType.body(12, color: AlphaColors.mute),
                ),
              const SizedBox(width: 8),
              PopupMenuButton<VoidCallback>(
                tooltip: 'More',
                color: const Color(0xFF1A1A1A),
                icon: const Icon(Icons.more_horiz, color: AlphaColors.mist),
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  if (music.isHost)
                    _item(
                      'Add to room queue',
                      () => music.addToRoomQueue([song.id]),
                    ),
                  _item('Add to playlist', () => _addToPlaylist(song)),
                  if (playlist != null &&
                      music.canManage(playlist, isAdmin: widget.isAdmin))
                    _item(
                      'Remove from playlist',
                      () => music.savePlaylist(
                        playlist.copyWith(
                          songIds: [
                            for (final id in playlist.songIds)
                              if (id != song.id) id,
                          ],
                        ),
                        isAdmin: widget.isAdmin,
                      ),
                    ),
                ],
              ),
              if (canRemove)
                IconButton(
                  tooltip: 'Remove song',
                  onPressed: () => _remove(song),
                  icon: const Icon(
                    Icons.delete_outline,
                    color: AlphaColors.mist,
                  ),
                )
              else
                const SizedBox(width: 48),
            ],
          ),
        ),
      ),
    );
  }

  PopupMenuItem<VoidCallback> _item(String label, VoidCallback action) =>
      PopupMenuItem(
        value: action,
        child: Text(label, style: AlphaType.body(13)),
      );

  Widget _dragSong(int index) => ReorderableDragStartListener(
    index: index,
    child: const Tooltip(
      message: 'Drag to move',
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Padding(
          padding: EdgeInsets.all(8),
          child: Icon(Icons.swap_vert, color: AlphaColors.mute),
        ),
      ),
    ),
  );

  Future<void> _upload() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: musicTypes.keys.toList(),
      );
      if (picked.isEmpty || !mounted) return;
      final file = picked.first;
      final size = file.lengthSync() ?? await file.length() ?? 0;
      if (!mounted) return;
      final path = file.path;
      String? problem;
      if (path == null || !musicTypes.containsKey(musicExtension(file.name))) {
        problem = 'Choose an MP3, M4A, or WAV file.';
      } else if (size > maxSongBytes) {
        problem = 'That file is larger than 30 MB.';
      }
      if (problem != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem)));
        return;
      }
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UploadDialog(
          music: music,
          path: path!,
          fileName: file.name,
          size: size,
        ),
      );
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The file could not be selected.')),
      );
    }
  }

  Future<void> _remove(Song song) async {
    final yes = await confirmTool(
      context,
      title: 'Remove song?',
      text: '“${song.title}” will be removed for everyone.',
      action: 'Remove',
    );
    if (yes) await music.deleteSong(song, isAdmin: widget.isAdmin);
  }

  // Playlists.

  Future<Playlist?> _newPlaylist({Song? first}) async {
    final name = await askToolName(
      context,
      title: 'New playlist',
      hint: 'Playlist name',
      action: 'Create',
    );
    if (name == null) return null;
    return music.createPlaylist(name, songs: [?first?.id]);
  }

  Future<void> _addToPlaylist(Song song) async {
    if (music.playlists.isEmpty) {
      await _newPlaylist(first: song);
      return;
    }
    final choice = await showDialog<Object>(
      context: context,
      builder: (context) => ToolDialog(
        title: 'Add to playlist',
        actions: [
          ToolButton(
            label: 'New playlist',
            icon: Icons.add,
            onTap: () => Navigator.of(context).pop(true),
          ),
        ],
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final playlist in music.playlists)
              if (music.canManage(playlist, isAdmin: widget.isAdmin))
                ListTile(
                  enabled: !playlist.songIds.contains(song.id),
                  title: Text(playlist.name),
                  trailing: playlist.songIds.contains(song.id)
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.of(context).pop(playlist),
                ),
          ],
        ),
      ),
    );
    if (choice is Playlist) {
      music.addToPlaylist(choice, song, isAdmin: widget.isAdmin);
    }
    if (choice == true && mounted) await _newPlaylist(first: song);
  }

  Widget _playlists() {
    for (final playlist in music.playlists) {
      if (playlist.id == _playlistId) return _playlist(playlist);
    }
    final create = ToolButton(
      label: 'New playlist',
      icon: Icons.add,
      onTap: () async {
        final made = await _newPlaylist();
        if (made != null && mounted) setState(() => _playlistId = made.id);
      },
    );
    if (music.playlists.isEmpty) {
      return ToolEmpty(
        icon: Icons.queue_music,
        text: 'No playlists yet. Create one for everyone.',
        action: create,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        create,
        const SizedBox(height: 14),
        Expanded(
          child: GridView.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 280,
              mainAxisExtent: 130,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: music.playlists.length,
            itemBuilder: (context, i) {
              final playlist = music.playlists[i];
              final ids = _ids(music.songsOf(playlist.songIds));
              return _card(
                onTap: () => setState(() => _playlistId = playlist.id),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      playlist.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(16, weight: FontWeight.w700),
                    ),
                    Text(
                      [
                        _count(ids.length, 'song'),
                        if (playlist.ownerName.isNotEmpty)
                          'by ${playlist.ownerName}',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(12, color: AlphaColors.mute),
                    ),
                    const Spacer(),
                    Align(
                      alignment: Alignment.centerRight,
                      child: ToolPlayButton(
                        tooltip: 'Play',
                        size: 40,
                        onTap: ids.isEmpty || !music.canControl
                            ? null
                            : () => music.play(ids.first, ids),
                        icon: Icons.play_arrow,
                      ),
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

  Future<void> _deletePlaylist(Playlist playlist) async {
    final yes = await confirmTool(
      context,
      title: 'Delete playlist?',
      text:
          '“${playlist.name}” will be deleted for everyone. Its songs stay in the library.',
      action: 'Delete',
    );
    if (yes) await music.deletePlaylist(playlist, isAdmin: widget.isAdmin);
  }

  String _count(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

  Widget _card({required Widget child, VoidCallback? onTap}) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: const BorderSide(color: AlphaColors.line),
    );
    return Material(
      color: AlphaColors.panel,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    );
  }

  Widget _playlist(Playlist playlist) {
    final songs = music.songsOf(playlist.songIds);
    final ids = _ids(songs);
    final manage = music.canManage(playlist, isAdmin: widget.isAdmin);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'All playlists',
              onPressed: () => setState(() => _playlistId = null),
              icon: const Icon(Icons.arrow_back, size: 20),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                playlist.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AlphaType.body(20, weight: FontWeight.w700),
              ),
            ),
            if (playlist.ownerName.isNotEmpty) ...[
              Text(
                'Created by ${playlist.ownerName}',
                style: AlphaType.body(12, color: AlphaColors.mute),
              ),
              const SizedBox(width: 8),
            ],
            if (manage) ...[
              IconButton(
                tooltip: 'Rename',
                icon: const Icon(Icons.edit_outlined, size: 20),
                onPressed: () async {
                  final name = await askToolName(
                    context,
                    title: 'Rename playlist',
                    hint: 'Playlist name',
                    action: 'Save',
                    initial: playlist.name,
                  );
                  if (name != null) {
                    music.savePlaylist(
                      playlist.copyWith(name: name),
                      isAdmin: widget.isAdmin,
                    );
                  }
                },
              ),
              IconButton(
                tooltip: 'Delete playlist',
                icon: const Icon(Icons.delete_outline, size: 20),
                onPressed: () => _deletePlaylist(playlist),
              ),
              const SizedBox(width: 8),
              ToolButton(
                label: 'Add songs',
                icon: Icons.add,
                primary: false,
                onTap: () => _pickSongs(playlist),
              ),
            ],
            if (music.isHost) ...[
              const SizedBox(width: 8),
              ToolButton(
                label: 'Queue in room',
                primary: false,
                onTap: ids.isEmpty ? null : () => music.addToRoomQueue(ids),
              ),
            ],
            const SizedBox(width: 8),
            ToolButton(
              label: 'Play',
              icon: Icons.play_arrow,
              onTap: ids.isEmpty || !music.canControl
                  ? null
                  : () => music.play(ids.first, ids),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: songs.isEmpty
              ? const ToolEmpty(
                  icon: Icons.queue_music,
                  text: 'This playlist is empty.',
                )
              : manage
              ? ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  itemCount: songs.length,
                  onReorderItem: (from, to) {
                    final moved = [...ids];
                    moved.insert(to, moved.removeAt(from));
                    music.savePlaylist(
                      playlist.copyWith(songIds: moved),
                      isAdmin: widget.isAdmin,
                    );
                  },
                  itemBuilder: (context, i) => Row(
                    key: ValueKey(songs[i].id),
                    children: [
                      _dragSong(i),
                      Expanded(
                        child: _songRow(songs[i], ids, playlist: playlist),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: songs.length,
                  itemBuilder: (context, i) =>
                      _songRow(songs[i], ids, playlist: playlist),
                ),
        ),
      ],
    );
  }

  Future<void> _pickSongs(Playlist playlist) async {
    final chosen = <String>[];
    var query = '';
    final available = [
      for (final song in music.songs)
        if (!playlist.songIds.contains(song.id)) song,
    ];
    final add = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final shown = [
            for (final song in available)
              if (song.matches(query)) song,
          ];
          return ToolDialog(
            title: 'Add songs',
            actions: [
              ToolButton(
                label: 'Cancel',
                primary: false,
                onTap: () => Navigator.of(context).pop(false),
              ),
              ToolButton(
                label: 'Add',
                onTap: chosen.isEmpty
                    ? null
                    : () => Navigator.of(context).pop(true),
              ),
            ],
            child: available.isEmpty
                ? Text(
                    'There are no more songs in the library to add.',
                    style: AlphaType.body(14, color: AlphaColors.mute),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        onChanged: (v) => update(() => query = v.trim()),
                        decoration: const InputDecoration(
                          hintText: 'Search',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Flexible(
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final song in shown)
                              CheckboxListTile(
                                value: chosen.contains(song.id),
                                title: Text(song.title),
                                subtitle: song.artist.isEmpty
                                    ? null
                                    : Text(song.artist),
                                onChanged: (on) => update(
                                  () => on == true
                                      ? chosen.add(song.id)
                                      : chosen.remove(song.id),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
          );
        },
      ),
    );
    if (add == true) {
      music.savePlaylist(
        playlist.copyWith(songIds: [...playlist.songIds, ...chosen]),
        isAdmin: widget.isAdmin,
      );
    }
  }

  // Rooms.

  Future<void> _enter(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    await action();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _createRoom() async {
    final first = music.myName.trim().split(' ').first;
    final name = await askToolName(
      context,
      title: 'Create room',
      hint: 'Room name',
      action: 'Create',
      initial: first.isEmpty ? '' : '$first’s room',
    );
    if (name != null && mounted) await _enter(() => music.createRoom(name));
  }

  Widget _rooms() {
    final rooms = music.rooms;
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
              final now = music.now;
              final host = room.member(room.hostAt(now) ?? '')?.name ?? '';
              final state = room.playback;
              return _card(
                child: Row(
                  children: [
                    state.playing
                        ? const SoundWave(
                            playing: true,
                            bars: 4,
                            color: AlphaColors.online,
                          )
                        : const Icon(Icons.headphones, color: AlphaColors.mist),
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
                              _count(room.active(now).length, 'listener'),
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
                    const SizedBox(width: 12),
                    ToolButton(
                      label: 'Join',
                      onTap: _busy
                          ? null
                          : () => _enter(() => music.joinRoom(room.id)),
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

  Widget _label(String text) => Text(
    text,
    style: AlphaType.mark(11, color: AlphaColors.mute, tracking: 1.4),
  );

  Widget _room(MusicRoom room) {
    final members = room.active(music.now);
    final queue = room.playback.queue;
    final upcoming = music.songsOf(queue.skip(room.playback.index + 1));
    final song = music.current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      room.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(20, weight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      song == null
                          ? 'Nothing playing yet'
                          : '${music.playing ? 'Now playing' : 'Paused'}: ${song.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AlphaType.body(13, color: AlphaColors.mist),
                    ),
                  ],
                ),
              ),
              if (song != null) ...[
                const SizedBox(width: 16),
                SoundWave(
                  playing: music.playing && !music.loading,
                  width: 200,
                  height: 44,
                  bars: 28,
                  level: music.volume,
                ),
                const SizedBox(width: 20),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (music.isHost)
                    ToolButton(
                      label: 'Close room',
                      primary: false,
                      onTap: () async {
                        final yes = await confirmTool(
                          context,
                          title: 'Close room?',
                          text: 'Music will stop for everyone in this room.',
                          action: 'Close room',
                        );
                        if (yes) await music.closeRoom();
                      },
                    ),
                  ToolButton(
                    label: 'Leave',
                    icon: Icons.logout,
                    primary: false,
                    onTap: music.leaveRoom,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 40,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _label('LISTENING · ${members.length}'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: ListView(
                          children: [
                            for (final member in members)
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: CircleAvatar(
                                  radius: 16,
                                  backgroundColor: AlphaColors.line,
                                  child: Text(
                                    member.name.isEmpty
                                        ? '?'
                                        : member.name[0].toUpperCase(),
                                    style: AlphaType.body(13),
                                  ),
                                ),
                                title: Text(
                                  member.id == music.me
                                      ? '${member.name} (you)'
                                      : member.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AlphaType.body(14),
                                ),
                                trailing: member.id == room.hostId
                                    ? Text(
                                        'HOST',
                                        style: AlphaType.mark(
                                          10,
                                          color: AlphaColors.online,
                                          tracking: 1,
                                        ),
                                      )
                                    : null,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 40,
                        child: Row(
                          children: [
                            ToolButton(
                              label: 'Songs',
                              primary: !_showQueue,
                              onTap: () => setState(() => _showQueue = false),
                            ),
                            const SizedBox(width: 8),
                            ToolButton(
                              label: 'Up next · ${upcoming.length}',
                              primary: _showQueue,
                              onTap: () => setState(() => _showQueue = true),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: !_showQueue
                            ? _library()
                            : upcoming.isEmpty
                            ? const ToolEmpty(
                                icon: Icons.queue_music,
                                text: 'Nothing else in the queue.',
                              )
                            : music.isHost
                            ? ReorderableListView.builder(
                                buildDefaultDragHandles: false,
                                itemCount: upcoming.length,
                                onReorderItem: (from, to) {
                                  final current = room.playback.songId;
                                  final at = queue.indexOf(current);
                                  final head = at < 0
                                      ? const <String>[]
                                      : queue.sublist(0, at + 1);
                                  final moved = [
                                    for (final song in upcoming) song.id,
                                  ];
                                  moved.insert(to, moved.removeAt(from));
                                  music.saveRoomQueue([...head, ...moved]);
                                },
                                itemBuilder: (context, i) => Row(
                                  key: ValueKey(upcoming[i].id),
                                  children: [
                                    _dragSong(i),
                                    Expanded(
                                      child: _songRow(upcoming[i], queue),
                                    ),
                                  ],
                                ),
                              )
                            : ListView.builder(
                                itemCount: upcoming.length,
                                itemBuilder: (context, i) =>
                                    _songRow(upcoming[i], queue),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _UploadDialog extends StatefulWidget {
  const _UploadDialog({
    required this.music,
    required this.path,
    required this.fileName,
    required this.size,
  });

  final MusicController music;
  final String path;
  final String fileName;
  final int size;

  @override
  State<_UploadDialog> createState() => _UploadDialogState();
}

class _UploadDialogState extends State<_UploadDialog> {
  late final TextEditingController _title;
  late final TextEditingController _artist;
  bool _saving = false;
  double _progress = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    final base = widget.fileName
        .substring(0, widget.fileName.lastIndexOf('.'))
        .replaceAll('_', ' ')
        .trim();
    final parts = base.split(' - ');
    final split = parts.length > 1;
    _artist = TextEditingController(text: split ? parts.first.trim() : '');
    _title = TextEditingController(
      text: split ? parts.skip(1).join(' - ').trim() : base,
    );
  }

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
      _progress = 0;
    });
    try {
      await widget.music.upload(
        path: widget.path,
        fileName: widget.fileName,
        size: widget.size,
        title: _title.text.trim(),
        artist: _artist.text.trim(),
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      if (mounted) Navigator.of(context).pop();
    } on Object catch (error) {
      debugPrint('Song was not uploaded: $error');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'The song was not uploaded. Check the file and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: ToolDialog(
        title: 'Upload song',
        actions: [
          ToolButton(
            label: 'Cancel',
            primary: false,
            onTap: _saving ? null : () => Navigator.of(context).pop(),
          ),
          ToolButton(
            label: _saving
                ? 'Uploading ${(_progress * 100).round()}%'
                : 'Upload',
            onTap: _saving || _title.text.trim().isEmpty ? null : _save,
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.fileName} · Everyone will be able to play this song.',
              style: AlphaType.body(12, color: AlphaColors.mute),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _title,
              enabled: !_saving,
              maxLength: 100,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Title',
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _artist,
              enabled: !_saving,
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Artist (optional)',
                counterText: '',
              ),
            ),
            if (_saving) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(value: _progress == 0 ? null : _progress),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: AlphaType.body(13, color: AlphaColors.warning),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
