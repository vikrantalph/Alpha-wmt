import 'package:material_ui/material_ui.dart';

import '../../../data/firestore/rating_directory.dart';
import '../../../domain/models/rating.dart';
import '../../core/alpha_theme.dart';
import '../../core/view_refresh.dart';
import '../../core/format.dart';
import '../rating/rating_widgets.dart';

/// Admin view of every 360° rating, one month at a time.
class AdminRatings extends StatefulWidget {
  const AdminRatings({super.key});

  @override
  State<AdminRatings> createState() => _AdminRatingsState();
}

class _AdminRatingsState extends State<AdminRatings> with ReloadOnRefresh {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  final Map<String, List<PeerRating>> _cache = {};
  List<PeerRating>? _ratings;
  bool _loading = false;
  String? _error;
  String _query = '';

  /// Groups by the person who gave the rating, or by who received it.
  bool _given = true;

  String get _key => ratingMonthKey(_month);

  bool get _isCurrent {
    final now = DateTime.now();
    return _month.year == now.year && _month.month == now.month;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Future<void> reloadView() => _load(force: true);

  Future<void> _load({bool force = false}) async {
    final key = _key;
    final cached = _cache[key];
    if (cached != null && !force) {
      setState(() {
        _ratings = cached;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final rows = await RatingDirectory.forMonth(key);
    if (!mounted || key != _key) return;
    setState(() {
      _loading = false;
      if (rows == null) {
        _error = 'Ratings were not loaded.';
      } else {
        _cache[key] = rows;
        _ratings = rows;
      }
    });
  }

  void _shift(int months) {
    final next = DateTime(_month.year, _month.month + months);
    final now = DateTime.now();
    if (next.isAfter(DateTime(now.year, now.month))) return;
    setState(() => _month = next);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final ratings = _ratings ?? const <PeerRating>[];
    final needle = _query.trim().toLowerCase();
    final groups = <String, List<PeerRating>>{};
    for (final rating in ratings) {
      final match =
          needle.isEmpty ||
          rating.rateeName.toLowerCase().contains(needle) ||
          rating.raterName.toLowerCase().contains(needle);
      if (!match) continue;
      (groups[_given ? rating.raterId : rating.rateeId] ??= []).add(rating);
    }
    final people = groups.entries.toList()
      ..sort(
        (a, b) => _given
            ? a.value.first.raterName.toLowerCase().compareTo(
                b.value.first.raterName.toLowerCase(),
              )
            : _avg(b.value).compareTo(_avg(a.value)),
      );
    final raters = {for (final rating in ratings) rating.raterId}.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _RoundButton(icon: Icons.chevron_left, onTap: () => _shift(-1)),
            Expanded(
              child: Column(
                children: [
                  Text(
                    '360° FEEDBACK',
                    style: AlphaType.mark(
                      10,
                      color: AlphaColors.mist,
                      tracking: 1.8,
                    ),
                  ),
                  Text(
                    ratingMonthLabel(_key),
                    style: AlphaType.body(18, weight: FontWeight.w800),
                  ),
                ],
              ),
            ),
            _RoundButton(
              icon: Icons.chevron_right,
              onTap: _isCurrent ? null : () => _shift(1),
            ),
            const SizedBox(width: 6),
            _RoundButton(
              icon: Icons.refresh,
              onTap: _loading ? null : () => _load(force: true),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _Stat(label: 'RATINGS', value: '${ratings.length}'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Stat(
                label: 'PEOPLE RATED',
                value: '${{for (final r in ratings) r.rateeId}.length}',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Stat(label: 'RATERS', value: '$raters'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _ModeSwitch(
          given: _given,
          onChanged: (value) => setState(() => _given = value),
        ),
        const SizedBox(height: 10),
        TextField(
          style: AlphaType.body(14),
          decoration: const InputDecoration(
            hintText: 'Search by person',
            prefixIcon: Icon(Icons.search, size: 18),
            isDense: true,
          ),
          onChanged: (value) => setState(() => _query = value),
        ),
        const SizedBox(height: 12),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(
              child: CircularProgressIndicator(color: AlphaColors.white),
            ),
          )
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _error!,
              style: AlphaType.body(14, color: AlphaColors.warning),
            ),
          )
        else if (people.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                ratings.isEmpty
                    ? 'No ratings for ${ratingMonthLabel(_key)} yet.'
                    : 'Nobody matches.',
                style: AlphaType.body(14, color: AlphaColors.mist),
              ),
            ),
          )
        else
          for (final entry in people)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _PersonCard(
                ratings: entry.value,
                given: _given,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => _PersonRatingsPage(
                      ratings: entry.value,
                      given: _given,
                      month: _key,
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

double _avg(List<PeerRating> ratings) {
  if (ratings.isEmpty) return 0;
  return ratings.fold<double>(0, (sum, r) => sum + r.average) / ratings.length;
}

double _areaAvg(List<PeerRating> ratings, String key) {
  final values = [for (final rating in ratings) ?rating.scores[key]];
  if (values.isEmpty) return 0;
  return values.fold<int>(0, (sum, v) => sum + v) / values.length;
}

class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({required this.given, required this.onChanged});

  final bool given;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget option(String label, bool value) {
      final selected = given == value;
      return Expanded(
        child: Material(
          color: selected ? AlphaColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            onTap: selected ? null : () => onChanged(value),
            borderRadius: BorderRadius.circular(999),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Center(
                child: Text(
                  label,
                  style: AlphaType.mark(
                    11,
                    color: selected ? AlphaColors.black : AlphaColors.mist,
                    tracking: 1.4,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Row(children: [option('GIVEN', true), option('RECEIVED', false)]),
    );
  }
}

String _summary(List<PeerRating> ratings, {required bool given}) {
  final count = ratings.length;
  if (given) return 'Rated $count ${count == 1 ? 'person' : 'people'}';
  return count == 1 ? '1 rating' : '$count ratings';
}

class _PersonCard extends StatelessWidget {
  const _PersonCard({
    required this.ratings,
    required this.given,
    required this.onTap,
  });

  final List<PeerRating> ratings;

  /// True when [ratings] were all given by one person.
  final bool given;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final first = ratings.first;
    final name = given ? first.raterName : first.rateeName;
    final average = _avg(ratings);
    return Container(
      decoration: alphaPanel(),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                RatingFace(name: name, size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AlphaType.body(16, weight: FontWeight.w800),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          StarRow(value: average.round(), size: 14),
                          const SizedBox(width: 6),
                          Text(
                            _summary(ratings, given: given),
                            style: AlphaType.body(12, color: AlphaColors.mute),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Text(average.toStringAsFixed(1), style: AlphaType.figures(28)),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right, color: AlphaColors.mist),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One person's ratings for the month, given or received.
class _PersonRatingsPage extends StatelessWidget {
  const _PersonRatingsPage({
    required this.ratings,
    required this.given,
    required this.month,
  });

  final List<PeerRating> ratings;
  final bool given;
  final String month;

  @override
  Widget build(BuildContext context) {
    final first = ratings.first;
    final name = given ? first.raterName : first.rateeName;
    final average = _avg(ratings);
    final rows = [...ratings]
      ..sort(
        (a, b) => (given ? a.rateeName : a.raterName).toLowerCase().compareTo(
          (given ? b.rateeName : b.raterName).toLowerCase(),
        ),
      );
    return Scaffold(
      backgroundColor: AlphaColors.black,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 20, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.arrow_back,
                      color: AlphaColors.white,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    given ? '360° GIVEN' : '360° RECEIVED',
                    style: AlphaType.mark(
                      11,
                      color: AlphaColors.mist,
                      tracking: 1.8,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 960),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                    children: [
                      Row(
                        children: [
                          RatingFace(name: name, size: 56),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  style: AlphaType.body(
                                    22,
                                    weight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${ratingMonthLabel(month)}  ·  '
                                  '${_summary(ratings, given: given)}',
                                  style: AlphaType.body(
                                    13,
                                    color: AlphaColors.mute,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                average.toStringAsFixed(1),
                                style: AlphaType.figures(34),
                              ),
                              Text(
                                given ? 'AVG GIVEN' : 'AVG SCORE',
                                style: AlphaType.body(
                                  10,
                                  color: AlphaColors.mute,
                                  tracking: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      if (!given) ...[
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                          decoration: alphaPanel(),
                          child: Column(
                            children: [
                              for (final area in ratingAreas)
                                _AreaBar(
                                  label: area.label,
                                  value: _areaAvg(ratings, area.key),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                      ],
                      Text(
                        given ? 'GAVE RATINGS TO' : 'RATED BY',
                        style: AlphaType.mark(
                          10,
                          color: AlphaColors.mist,
                          tracking: 1.4,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        decoration: alphaPanel(),
                        clipBehavior: Clip.antiAlias,
                        child: Material(
                          color: Colors.transparent,
                          child: Column(
                            children: [
                              for (var i = 0; i < rows.length; i++) ...[
                                if (i > 0)
                                  const Divider(
                                    height: 1,
                                    color: AlphaColors.line,
                                  ),
                                _FeedbackRow(
                                  rating: rows[i],
                                  given: given,
                                  onTap: () => showDialog<void>(
                                    context: context,
                                    builder: (context) =>
                                        _RatingDetail(rating: rows[i]),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AreaBar extends StatelessWidget {
  const _AreaBar({required this.label, required this.value});

  final String label;
  final double value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          SizedBox(
            width: 150,
            child: Text(
              label,
              style: AlphaType.body(13, color: AlphaColors.mist),
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: value / 5,
                minHeight: 6,
                color: AlphaColors.white,
                backgroundColor: AlphaColors.ghost,
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 28,
            child: Text(
              value.toStringAsFixed(1),
              textAlign: TextAlign.right,
              style: AlphaType.body(13, weight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _FeedbackRow extends StatelessWidget {
  const _FeedbackRow({
    required this.rating,
    required this.given,
    required this.onTap,
  });

  final PeerRating rating;

  /// Shows who received the rating instead of who gave it.
  final bool given;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RatingFace(
              name: given ? rating.rateeName : rating.raterName,
              size: 30,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          given
                              ? 'to ${rating.rateeName}'
                              : 'by ${rating.raterName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AlphaType.body(13, weight: FontWeight.w700),
                        ),
                      ),
                      Text(
                        rating.average.toStringAsFixed(1),
                        style: AlphaType.body(13, weight: FontWeight.w800),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.star_rounded,
                        size: 14,
                        color: AlphaColors.white,
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    rating.comment,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AlphaType.body(13, color: AlphaColors.mist),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RatingDetail extends StatelessWidget {
  const _RatingDetail({required this.rating});

  final PeerRating rating;

  @override
  Widget build(BuildContext context) {
    final at = rating.createdAt;
    return Dialog(
      backgroundColor: AlphaColors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AlphaColors.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '360° REVIEW FOR ${rating.rateeName.toUpperCase()}',
                      style: AlphaType.mark(11, tracking: 1.4),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: AlphaColors.white),
                  ),
                ],
              ),
              Text(
                'By ${rating.raterName}  ·  ${ratingMonthLabel(rating.month)}'
                '${at == null ? '' : '  ·  ${formatDay(at)}'}',
                style: AlphaType.body(13, color: AlphaColors.mute),
              ),
              const SizedBox(height: 14),
              for (final area in ratingAreas)
                Padding(
                  padding: const EdgeInsets.only(right: 8, bottom: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(area.label, style: AlphaType.body(14)),
                      ),
                      StarRow(value: rating.scores[area.key] ?? 0, size: 18),
                    ],
                  ),
                ),
              const Divider(color: AlphaColors.line),
              Padding(
                padding: const EdgeInsets.only(right: 8, top: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Average',
                        style: AlphaType.body(14, weight: FontWeight.w800),
                      ),
                    ),
                    Text(
                      rating.average.toStringAsFixed(1),
                      style: AlphaType.figures(22),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'COMMENTS / SUGGESTIONS / ISSUES',
                style: AlphaType.mark(
                  10,
                  color: AlphaColors.mist,
                  tracking: 1.4,
                ),
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: SelectableText(
                  rating.comment,
                  style: AlphaType.body(14, height: 1.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AlphaColors.panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AlphaColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: AlphaType.figures(24)),
          const SizedBox(height: 2),
          Text(
            label,
            style: AlphaType.body(10, color: AlphaColors.mute, tracking: 1.2),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AlphaColors.panel,
      shape: const CircleBorder(side: BorderSide(color: AlphaColors.line)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 38,
          height: 38,
          child: Icon(
            icon,
            size: 20,
            color: onTap == null ? AlphaColors.ghost : AlphaColors.white,
          ),
        ),
      ),
    );
  }
}

/// The admin 360° tab.
class AdminRatingsPage extends StatelessWidget {
  const AdminRatingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '360° RATINGS',
                style: AlphaType.mark(11, color: AlphaColors.mist, tracking: 2),
              ),
              Text('Feedback', style: AlphaType.display(48)),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 96),
            children: const [AdminRatings()],
          ),
        ),
      ],
    );
  }
}
