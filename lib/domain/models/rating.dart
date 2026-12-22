class RatingArea {
  const RatingArea(this.key, this.label, this.hint);

  final String key;
  final String label;
  final String hint;
}

const ratingAreas = [
  RatingArea(
    'communication',
    'Communication Skills',
    'Shares updates clearly and listens well.',
  ),
  RatingArea(
    'collaboration',
    'Collaboration',
    'Works smoothly with others toward shared goals.',
  ),
  RatingArea(
    'initiative',
    'Initiative',
    'Steps up without waiting to be asked.',
  ),
  RatingArea(
    'adaptability',
    'Adaptability',
    'Handles change and new priorities calmly.',
  ),
  RatingArea('teamwork', 'Teamwork', 'Supports the team and shares the load.'),
  RatingArea('learning', 'Learning', 'Picks up new skills and takes feedback.'),
  RatingArea(
    'dependability',
    'Dependability',
    'Delivers on time and keeps promises.',
  ),
];

const ratingWords = ['Poor', 'Fair', 'Good', 'Very good', 'Excellent'];

/// One person's 360° feedback for a teammate in one month.
class PeerRating {
  const PeerRating({
    required this.raterId,
    required this.raterName,
    required this.rateeId,
    required this.rateeName,
    required this.month,
    required this.scores,
    required this.comment,
    this.createdAt,
  });

  final String raterId;
  final String raterName;
  final String rateeId;
  final String rateeName;

  /// `YYYY-MM`.
  final String month;
  final Map<String, int> scores;
  final String comment;
  final DateTime? createdAt;

  double get average {
    if (scores.isEmpty) return 0;
    final total = scores.values.fold<int>(0, (sum, value) => sum + value);
    return total / scores.length;
  }

  static PeerRating? fromMap(Map<String, dynamic> data, {DateTime? createdAt}) {
    final rater = data['rater_id']?.toString().trim().toUpperCase() ?? '';
    final ratee = data['ratee_id']?.toString().trim().toUpperCase() ?? '';
    final month = data['month']?.toString() ?? '';
    if (rater.isEmpty || ratee.isEmpty || month.isEmpty) return null;
    final scores = <String, int>{};
    final raw = data['scores'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final value = entry.value;
        if (value is num) scores[entry.key.toString()] = value.toInt();
      }
    }
    return PeerRating(
      raterId: rater,
      raterName: data['rater_name']?.toString() ?? rater,
      rateeId: ratee,
      rateeName: data['ratee_name']?.toString() ?? ratee,
      month: month,
      scores: scores,
      comment: data['comment']?.toString() ?? '',
      createdAt: createdAt,
    );
  }
}

String ratingMonthKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}';

DateTime? ratingMonthOf(String key) {
  final parts = key.split('-');
  if (parts.length != 2) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  if (year == null || month == null || month < 1 || month > 12) return null;
  return DateTime(year, month);
}

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String ratingMonthLabel(String key) {
  final date = ratingMonthOf(key);
  if (date == null) return key;
  return '${_monthNames[date.month - 1]} ${date.year}';
}
