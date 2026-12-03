import 'package:flutter_test/flutter_test.dart';
import 'package:studybuddy/core/data/question_bank.dart';
import 'package:studybuddy/models/models.dart';

void main() {
  final all = QuestionBank.all;

  List<McqQuestion> of(String subject) =>
      all.where((q) => q.subject == subject).toList();

  test('ids are unique', () {
    final ids = all.map((q) => q.id).toList();
    expect(ids.toSet().length, ids.length);
  });

  test('every question is well formed', () {
    for (final q in all) {
      expect(q.options.length, 4, reason: '${q.id} must have 4 options');
      for (final o in q.options) {
        expect(o.trim().isNotEmpty, isTrue, reason: '${q.id} empty option');
      }
      expect(
        q.options.map((o) => o.trim().toLowerCase()).toSet().length,
        4,
        reason: '${q.id} has duplicate options',
      );
      expect(q.correct, inInclusiveRange(0, 3), reason: '${q.id} correct');
      expect(q.text.trim(), isNotEmpty, reason: '${q.id} text');
      expect(q.explanation.trim(), isNotEmpty, reason: '${q.id} explanation');
      expect(q.difficulty, inInclusiveRange(1, 3), reason: '${q.id} difficulty');
      expect(
        QuestionBank.subjects.contains(q.subject),
        isTrue,
        reason: '${q.id} unknown subject ${q.subject}',
      );
      expect(q.topic.trim(), isNotEmpty, reason: '${q.id} topic');
    }
  });

  test('question texts are unique (case-insensitive)', () {
    final seen = <String>{};
    for (final q in all) {
      final key = q.text.trim().toLowerCase();
      expect(seen.add(key), isTrue, reason: 'duplicate text in ${q.id}');
    }
  });

  group('per-subject coverage', () {
    for (final subject in QuestionBank.subjects) {
      test(subject, () {
        final qs = of(subject);
        expect(qs.length, greaterThanOrEqualTo(90));
        expect(QuestionBank.topicsFor(subject).length, greaterThanOrEqualTo(6));
        for (final d in [1, 2, 3]) {
          expect(
            qs.where((q) => q.difficulty == d).length,
            greaterThanOrEqualTo(15),
            reason: '$subject difficulty $d',
          );
        }
        for (var i = 0; i < 4; i++) {
          final share = qs.where((q) => q.correct == i).length / qs.length;
          expect(
            share,
            inInclusiveRange(0.15, 0.35),
            reason: '$subject answer index $i share $share',
          );
        }
      });
    }
  });

  test('pick returns the requested number of hard questions', () {
    final picked = QuestionBank.pick(
      subject: 'Physics',
      count: 10,
      difficulty: 3,
      seed: 7,
    );
    expect(picked.length, 10);
    expect(picked.every((q) => q.difficulty == 3), isTrue);
    expect(picked.every((q) => q.subject == 'Physics'), isTrue);
    expect(picked.map((q) => q.id).toSet().length, 10);
  });
}
