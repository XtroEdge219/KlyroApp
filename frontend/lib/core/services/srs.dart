import 'dart:math' as math;

import '../../models/models.dart';

enum SrsRating { again, hard, good, easy }

/// Spaced-repetition scheduler (a trimmed SM-2): each successful review
/// stretches the interval by the card's ease, "Again" resets it and costs
/// ease. Pure functions, so the screen can preview the next interval on the
/// buttons and the tests can pin the schedule down.
class Srs {
  Srs._();

  static const minEase = 130;
  static const maxEase = 400;

  /// Cards whose interval reaches this many days count as mastered.
  static const masteredDays = 21;

  /// No card waits longer than a year, however easy it is.
  static const maxDays = 365;

  static const relearn = Duration(minutes: 10);

  static Flashcard review(Flashcard c, SrsRating r, DateTime now) {
    if (r == SrsRating.again) {
      return Flashcard(
        id: c.id,
        front: c.front,
        back: c.back,
        source: c.source,
        mastered: false,
        dueAt: now.add(relearn),
        intervalDays: 0,
        easeX100: math.max(minEase, c.easeX100 - 20),
        reps: 0,
        lapses: c.lapses + 1,
      );
    }
    final days = nextDays(c, r);
    final ease = switch (r) {
      SrsRating.hard => math.max(minEase, c.easeX100 - 15),
      SrsRating.easy => math.min(maxEase, c.easeX100 + 15),
      _ => c.easeX100,
    };
    return Flashcard(
      id: c.id,
      front: c.front,
      back: c.back,
      source: c.source,
      mastered: days >= masteredDays,
      dueAt: now.add(Duration(days: days)),
      intervalDays: days,
      easeX100: ease,
      reps: c.reps + 1,
      lapses: c.lapses,
    );
  }

  /// Days until the card comes back after a Hard / Good / Easy answer.
  static int nextDays(Flashcard c, SrsRating r) {
    if (c.reps == 0) {
      return switch (r) {
        SrsRating.hard => 1,
        SrsRating.good => 2,
        _ => 4,
      };
    }
    final prev = math.max(1, c.intervalDays);
    final ease = c.easeX100 / 100;
    final raw = switch (r) {
      SrsRating.hard => prev * 1.2,
      SrsRating.good => prev * ease,
      _ => prev * ease * 1.3,
    };
    final floor = r == SrsRating.hard ? prev : prev + 1;
    return math.min(maxDays, math.max(floor, raw.round()));
  }

  /// Short label for a rating button, e.g. "10 min", "3 days", "2 mo".
  static String hint(Flashcard c, SrsRating r) {
    if (r == SrsRating.again) return '${relearn.inMinutes} min';
    final d = nextDays(c, r);
    if (d < 14) return d == 1 ? '1 day' : '$d days';
    if (d < 60) return '${(d / 7).round()} wk';
    if (d < 365) return '${(d / 30).round()} mo';
    return '${(d / 365).toStringAsFixed(1)} yr';
  }
}
