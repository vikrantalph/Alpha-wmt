import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../domain/models/rating.dart';

enum RatingSubmit { saved, alreadyRated, failed }

/// 360° feedback in `rating/{RATER}_{RATEE}_{YYYY-MM}`.
///
/// The id allows one rating per person per teammate per month, and a
/// submitted rating is never overwritten.
class RatingDirectory {
  static final _ratings = FirebaseFirestore.instance.collection('rating');

  static String _id(String raterId, String rateeId, String month) =>
      '${raterId.trim().toUpperCase()}_${rateeId.trim().toUpperCase()}_$month';

  static PeerRating? _of(Map<String, dynamic> data) {
    final created = data['created_at'];
    return PeerRating.fromMap(
      data,
      createdAt: created is Timestamp ? created.toDate() : null,
    );
  }

  /// Teammate ids this person already rated in [month].
  static Future<Map<String, DateTime?>?> ratedBy(
    String raterId,
    String month,
  ) async {
    try {
      final snap = await _ratings
          .where('rater_id', isEqualTo: raterId.trim().toUpperCase())
          .where('month', isEqualTo: month)
          .get();
      return {
        for (final doc in snap.docs)
          if (_of(doc.data()) case final rating?)
            rating.rateeId: rating.createdAt,
      };
    } on Object catch (error, stack) {
      debugPrint('Ratings were not read: $error\n$stack');
      return null;
    }
  }

  static Future<RatingSubmit> submit({
    required String raterId,
    required String raterName,
    required String rateeId,
    required String rateeName,
    required String month,
    required Map<String, int> scores,
    required String comment,
  }) async {
    final rater = raterId.trim().toUpperCase();
    final ratee = rateeId.trim().toUpperCase();
    final ref = _ratings.doc(_id(rater, ratee, month));
    try {
      return await FirebaseFirestore.instance.runTransaction((tx) async {
        final current = await tx.get(ref);
        if (current.exists) return RatingSubmit.alreadyRated;
        final total = scores.values.fold<int>(0, (acc, value) => acc + value);
        tx.set(ref, {
          'rater_id': rater,
          'rater_name': raterName.trim(),
          'ratee_id': ratee,
          'ratee_name': rateeName.trim(),
          'month': month,
          'scores': scores,
          'average': scores.isEmpty ? 0 : total / scores.length,
          'comment': comment.trim(),
          'created_at': FieldValue.serverTimestamp(),
        });
        return RatingSubmit.saved;
      });
    } on Object catch (error, stack) {
      debugPrint('Rating was not saved: $error\n$stack');
      return RatingSubmit.failed;
    }
  }

  /// Every rating given in [month]. Admin only.
  static Future<List<PeerRating>?> forMonth(String month) async {
    try {
      final snap = await _ratings.where('month', isEqualTo: month).get();
      return [for (final doc in snap.docs) ?_of(doc.data())];
    } on Object catch (error, stack) {
      debugPrint('Month ratings were not read: $error\n$stack');
      return null;
    }
  }
}
