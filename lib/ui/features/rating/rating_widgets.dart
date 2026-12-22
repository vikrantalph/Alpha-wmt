import 'package:material_ui/material_ui.dart';

import '../../../data/firestore/office_directory.dart';
import '../../../domain/models/rating.dart';
import '../../core/alpha_theme.dart';
import '../../core/format.dart';

class StarRow extends StatelessWidget {
  const StarRow({
    super.key,
    required this.value,
    this.size = 26,
    this.onChanged,
  });

  final int value;
  final double size;

  /// Null shows the stars read only.
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var star = 1; star <= 5; star++)
          onChanged == null
              ? Padding(
                  padding: EdgeInsets.only(right: size * 0.08),
                  child: _Star(filled: star <= value, size: size),
                )
              : Tooltip(
                  message: ratingWords[star - 1],
                  waitDuration: const Duration(milliseconds: 400),
                  child: InkResponse(
                    onTap: () => onChanged!(star),
                    radius: size * 0.8,
                    child: Padding(
                      padding: EdgeInsets.all(size * 0.12),
                      child: _Star(filled: star <= value, size: size),
                    ),
                  ),
                ),
      ],
    );
  }
}

class _Star extends StatelessWidget {
  const _Star({required this.filled, required this.size});

  final bool filled;
  final double size;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AlphaMotion.press,
      transitionBuilder: (child, animation) =>
          ScaleTransition(scale: animation, child: child),
      child: Icon(
        filled ? Icons.star_rounded : Icons.star_outline_rounded,
        key: ValueKey(filled),
        size: size,
        color: filled ? AlphaColors.white : AlphaColors.ghost,
      ),
    );
  }
}

class RatingAreaRow extends StatelessWidget {
  const RatingAreaRow({
    super.key,
    required this.area,
    required this.value,
    required this.onChanged,
  });

  final RatingArea area;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final stars = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        StarRow(value: value, onChanged: onChanged),
        SizedBox(
          height: 16,
          child: Text(
            value == 0 ? 'Tap to rate' : ratingWords[value - 1],
            style: AlphaType.body(
              11,
              color: value == 0 ? AlphaColors.mute : AlphaColors.mist,
              weight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(area.label, style: AlphaType.body(15, weight: FontWeight.w700)),
        Text(area.hint, style: AlphaType.body(12, color: AlphaColors.mute)),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 420) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label,
                const SizedBox(height: 4),
                Align(alignment: Alignment.centerRight, child: stars),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: label),
              const SizedBox(width: 12),
              stars,
            ],
          );
        },
      ),
    );
  }
}

class RatingFace extends StatelessWidget {
  const RatingFace({super.key, required this.name, this.size = 36});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final letters = initialsOf(name);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        shape: BoxShape.circle,
        border: Border.all(color: AlphaColors.line),
      ),
      child: Text(
        letters.isEmpty ? '?' : letters,
        style: AlphaType.mark(
          size * 0.34,
          color: AlphaColors.mist,
          tracking: 0,
        ),
      ),
    );
  }
}

class RatingSection extends StatelessWidget {
  const RatingSection({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
      child: Text(
        label,
        style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 1.6),
      ),
    );
  }
}

class RatingPersonTile extends StatelessWidget {
  const RatingPersonTile({
    super.key,
    required this.person,
    required this.rated,
    required this.selected,
    required this.onTap,
  });

  final OfficePerson person;
  final bool rated;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = selected ? AlphaColors.black : AlphaColors.white;
    final soft = selected ? AlphaColors.ghost : AlphaColors.mute;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? AlphaColors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                RatingFace(name: person.name),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        person.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(
                          14,
                          color: ink,
                          weight: FontWeight.w700,
                        ),
                      ),
                      if (person.department.isNotEmpty)
                        Text(
                          person.department,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AlphaType.body(12, color: soft),
                        ),
                    ],
                  ),
                ),
                if (rated)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: soft),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check, size: 12, color: soft),
                        const SizedBox(width: 4),
                        Text(
                          'RATED',
                          style: AlphaType.mark(9, color: soft, tracking: 1),
                        ),
                      ],
                    ),
                  )
                else
                  Icon(Icons.chevron_right, size: 18, color: soft),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class RatingEmpty extends StatelessWidget {
  const RatingEmpty({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.star_outline_rounded,
                size: 56,
                color: AlphaColors.mist,
              ),
              const SizedBox(height: 14),
              Text(
                'Pick a teammate',
                textAlign: TextAlign.center,
                style: AlphaType.display(36),
              ),
              const SizedBox(height: 8),
              Text(
                'Choose your manager or a peer on the left. Each person can be rated once a month, and only admins see the ratings.',
                textAlign: TextAlign.center,
                style: AlphaType.body(14, color: AlphaColors.mist),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class RatingDone extends StatelessWidget {
  const RatingDone({super.key, required this.name, this.at, this.onBack});

  final String name;
  final DateTime? at;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1);
    return Stack(
      children: [
        Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: const BoxDecoration(
                      color: AlphaColors.white,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.check,
                      size: 32,
                      color: AlphaColors.black,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Rated',
                    textAlign: TextAlign.center,
                    style: AlphaType.display(40),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'You rated $name ${at == null ? 'this month' : 'on ${formatDay(at!)}'}. '
                    'It is locked and only admins can see it. '
                    'You can rate again from ${formatDay(next)}.',
                    textAlign: TextAlign.center,
                    style: AlphaType.body(14, color: AlphaColors.mist),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (onBack != null)
          Positioned(
            top: 8,
            left: 8,
            child: IconButton(
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back, color: AlphaColors.white),
            ),
          ),
      ],
    );
  }
}
