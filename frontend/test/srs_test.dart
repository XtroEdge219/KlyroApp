import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/services/api/codec.dart';
import 'package:studybuddy/core/services/srs.dart';
import 'package:studybuddy/models/models.dart';

void main() {
  final now = DateTime(2026, 3, 1, 9);
  const fresh = Flashcard(id: 'c', front: 'Q', back: 'A');

  group('Srs.review', () {
    test('a new card is due straight away', () {
      expect(fresh.isDue(now), isTrue);
    });

    test('first answers: hard 1 day, good 2, easy 4', () {
      expect(Srs.nextDays(fresh, SrsRating.hard), 1);
      expect(Srs.nextDays(fresh, SrsRating.good), 2);
      expect(Srs.nextDays(fresh, SrsRating.easy), 4);
    });

    test('good grows the interval by the ease; the card is then not due', () {
      final a = Srs.review(fresh, SrsRating.good, now);
      expect(a.intervalDays, 2);
      expect(a.reps, 1);
      expect(a.dueAt, now.add(const Duration(days: 2)));
      expect(a.isDue(now), isFalse);
      expect(a.isDue(now.add(const Duration(days: 2))), isTrue);

      final b = Srs.review(a, SrsRating.good, now);
      expect(b.intervalDays, 5); // 2 × 2.5
      final c = Srs.review(b, SrsRating.good, now);
      expect(c.intervalDays, 13); // 5 × 2.5 = 12.5 → 13
    });

    test('hard shrinks ease but never below the floor; easy raises it', () {
      var c = Srs.review(fresh, SrsRating.good, now);
      for (var i = 0; i < 20; i++) {
        c = Srs.review(c, SrsRating.hard, now);
      }
      expect(c.easeX100, Srs.minEase);
      expect(Srs.review(fresh, SrsRating.easy, now).easeX100, 265);
      var e = fresh;
      for (var i = 0; i < 30; i++) {
        e = Srs.review(e, SrsRating.easy, now);
      }
      expect(e.easeX100, Srs.maxEase);
    });

    test('again resets reps, counts a lapse and brings the card back soon', () {
      var c = Srs.review(fresh, SrsRating.good, now);
      c = Srs.review(c, SrsRating.good, now);
      final lapsed = Srs.review(c, SrsRating.again, now);
      expect(lapsed.reps, 0);
      expect(lapsed.intervalDays, 0);
      expect(lapsed.lapses, 1);
      expect(lapsed.easeX100, 230);
      expect(lapsed.dueAt, now.add(Srs.relearn));
      // It restarts from the short steps afterwards.
      expect(Srs.nextDays(lapsed, SrsRating.good), 2);
    });

    test('long intervals mark the card mastered; a lapse clears it', () {
      var c = fresh;
      for (var i = 0; i < 5; i++) {
        c = Srs.review(c, SrsRating.easy, now);
      }
      expect(c.intervalDays, greaterThanOrEqualTo(Srs.masteredDays));
      expect(c.mastered, isTrue);
      expect(Srs.review(c, SrsRating.again, now).mastered, isFalse);
    });

    test('no rating moves the next review backwards', () {
      final c = Srs.review(fresh, SrsRating.good, now);
      for (final r in [SrsRating.hard, SrsRating.good, SrsRating.easy]) {
        expect(Srs.nextDays(c, r), greaterThanOrEqualTo(c.intervalDays));
      }
      expect(Srs.nextDays(c, SrsRating.good), greaterThan(c.intervalDays));
    });

    test('button hints are short and readable', () {
      expect(Srs.hint(fresh, SrsRating.again), '10 min');
      expect(Srs.hint(fresh, SrsRating.hard), '1 day');
      expect(Srs.hint(fresh, SrsRating.good), '2 days');
      const long = Flashcard(
        id: 'l',
        front: 'Q',
        back: 'A',
        intervalDays: 40,
        reps: 4,
      );
      expect(Srs.hint(long, SrsRating.good), '3 mo');
      expect(Srs.hint(long, SrsRating.hard), '7 wk');
    });
  });

  group('legacy cards', () {
    test('without a schedule, mastered means not due', () {
      const known = Flashcard(id: 'k', front: 'Q', back: 'A', mastered: true);
      expect(known.isDue(now), isFalse);
      expect(fresh.isDue(now), isTrue);
    });
  });

  group('codec', () {
    test('the schedule survives a round trip', () {
      final c = Srs.review(fresh, SrsRating.good, now);
      final back = flashcardFromApi({'id': 'c', ...flashcardToApi(c)});
      expect(back.dueAt, c.dueAt);
      expect(back.intervalDays, c.intervalDays);
      expect(back.easeX100, c.easeX100);
      expect(back.reps, c.reps);
      expect(back.lapses, c.lapses);
    });

    test('cards from an older server fall back to defaults', () {
      final c = flashcardFromApi({'id': 'x', 'front': 'Q', 'back': 'A'});
      expect(c.dueAt, isNull);
      expect(c.easeX100, 250);
      expect(c.reps, 0);
    });
  });
}
