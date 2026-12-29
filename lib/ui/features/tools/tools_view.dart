import 'package:material_ui/material_ui.dart';

import '../../../data/music/music_controller.dart';
import '../../core/alpha_theme.dart';
import 'music_view.dart';
import 'speed_test_view.dart';
import 'tools_widgets.dart';

class ToolsView extends StatelessWidget {
  const ToolsView({super.key, required this.music, required this.isAdmin});

  final MusicController music;
  final bool isAdmin;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: music,
      builder: (context, _) {
        void home() => music.show(ToolsPage.home);
        return Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 16),
          child: switch (music.page) {
            ToolsPage.speed => SpeedTestView(onBack: home),
            ToolsPage.music => MusicView(
              music: music,
              isAdmin: isAdmin,
              onBack: home,
            ),
            ToolsPage.home => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ToolHeader(
                  title: 'Tools',
                  subtitle: 'Handy extras for the workday.',
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: [
                    _ToolCard(
                      icon: Icons.speed,
                      title: 'Check net speed',
                      text: 'Measure your ping, download, and upload speed.',
                      onTap: () => music.show(ToolsPage.speed),
                    ),
                    _ToolCard(
                      icon: Icons.headphones,
                      title: 'Play songs together',
                      text: music.inRoom
                          ? 'You are in ${music.room?.name ?? 'a room'}.'
                          : 'Listen alone, build playlists, or join a room.',
                      onTap: () => music.show(ToolsPage.music),
                    ),
                  ],
                ),
              ],
            ),
          },
        );
      },
    );
  }
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({
    required this.icon,
    required this.title,
    required this.text,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(24),
      side: const BorderSide(color: AlphaColors.line),
    );
    return SizedBox(
      width: 340,
      child: Material(
        color: AlphaColors.panel,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AlphaColors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(icon, color: AlphaColors.black),
                    ),
                    const Spacer(),
                    const Icon(Icons.arrow_forward, color: AlphaColors.mute),
                  ],
                ),
                const SizedBox(height: 28),
                Text(title, style: AlphaType.body(19, weight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(text, style: AlphaType.body(13, color: AlphaColors.mute)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
