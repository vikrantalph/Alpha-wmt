import 'package:material_ui/material_ui.dart';

import '../../core/alpha_theme.dart';

class ToolButton extends StatelessWidget {
  const ToolButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.primary = true,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? AlphaColors.mute
        : primary
        ? AlphaColors.black
        : AlphaColors.white;
    return Material(
      color: primary && onTap != null ? AlphaColors.white : Colors.transparent,
      shape: StadiumBorder(
        side: BorderSide(
          color: primary && onTap != null
              ? AlphaColors.white
              : AlphaColors.ghost,
        ),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 17, color: color),
                const SizedBox(width: 7),
              ],
              Text(
                label,
                style: AlphaType.body(
                  13,
                  color: color,
                  weight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ToolHeader extends StatelessWidget {
  const ToolHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (onBack != null) ...[
          IconButton(
            tooltip: 'Back',
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AlphaType.display(34, height: 1.15),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AlphaType.body(13, color: AlphaColors.mute),
                ),
              ],
            ],
          ),
        ),
        for (final action in actions) ...[const SizedBox(width: 10), action],
      ],
    );
  }
}

class ToolEmpty extends StatelessWidget {
  const ToolEmpty({
    super.key,
    required this.icon,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: AlphaColors.mute),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: AlphaType.body(14, color: AlphaColors.mute),
          ),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}

class ToolDialog extends StatelessWidget {
  const ToolDialog({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
  });

  final String title;
  final Widget child;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AlphaColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: AlphaType.display(28, height: 1.15)),
              const SizedBox(height: 16),
              Flexible(child: child),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 20),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<String?> askToolName(
  BuildContext context, {
  required String title,
  required String hint,
  required String action,
  String initial = '',
  int maxLength = 50,
}) => showDialog<String>(
  context: context,
  builder: (_) => _NameDialog(
    title: title,
    hint: hint,
    action: action,
    initial: initial,
    maxLength: maxLength,
  ),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.hint,
    required this.action,
    required this.initial,
    required this.maxLength,
  });

  final String title, hint, action, initial;
  final int maxLength;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return ToolDialog(
      title: widget.title,
      actions: [
        ToolButton(
          label: 'Cancel',
          primary: false,
          onTap: () => Navigator.of(context).pop(),
        ),
        ToolButton(
          label: widget.action,
          onTap: _name.text.trim().isEmpty ? null : _done,
        ),
      ],
      child: TextField(
        controller: _name,
        autofocus: true,
        maxLength: widget.maxLength,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _done(),
        decoration: InputDecoration(hintText: widget.hint, counterText: ''),
      ),
    );
  }
}

Future<bool> confirmTool(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
}) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => ToolDialog(
      title: title,
      actions: [
        ToolButton(
          label: 'Cancel',
          primary: false,
          onTap: () => Navigator.of(context).pop(false),
        ),
        ToolButton(label: action, onTap: () => Navigator.of(context).pop(true)),
      ],
      child: Text(text, style: AlphaType.body(14, color: AlphaColors.mist)),
    ),
  );
  return yes ?? false;
}

/// A round play button. Colors are explicit because the app theme forces
/// icons to white.
class ToolPlayButton extends StatelessWidget {
  const ToolPlayButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 44,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      style: IconButton.styleFrom(
        fixedSize: Size.square(size),
        minimumSize: Size.square(size),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: AlphaColors.white,
        disabledBackgroundColor: AlphaColors.ghost,
        foregroundColor: AlphaColors.black,
        disabledForegroundColor: AlphaColors.mist,
      ),
      icon: Icon(
        icon,
        size: size * 0.6,
        color: enabled ? AlphaColors.black : AlphaColors.mist,
      ),
    );
  }
}
