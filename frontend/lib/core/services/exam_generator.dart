import 'dart:math';

import '../../models/models.dart';
import '../data/question_bank.dart';

/// A problem found while validating an exam before it moves to OMR sheets.
class ExamIssue {
  /// Zero-based question index, or -1 when the issue concerns the whole exam.
  final int index;
  final String message;
  const ExamIssue(this.index, this.message);
}

/// Builds exam questions from the offline [QuestionBank]. Everything here is
/// deterministic for a given seed so it can be unit tested.
class ExamGenerator {
  ExamGenerator._();

  static const int minQuestions = 5;
  static const int maxQuestions = 30;

  /// Default exam title for a subject, e.g. "Physics Quiz".
  static String defaultTitle(String subject) => '$subject Quiz';

  /// The bank only covers [QuestionBank.subjects]; other class subjects fall
  /// back to the first one so generation always has something to draw from.
  static String bankSubject(String? subject) =>
      subject != null && QuestionBank.subjects.contains(subject)
      ? subject
      : QuestionBank.subjects.first;

  static List<String> topicsFor(String? subject) =>
      QuestionBank.topicsFor(bankSubject(subject));

  static List<McqQuestion> _pool(String subject, Iterable<String> topics) {
    final s = bankSubject(subject);
    final wanted = topics.toSet();
    final pool = QuestionBank.all
        .where(
          (q) => q.subject == s && (wanted.isEmpty || wanted.contains(q.topic)),
        )
        .toList();
    if (pool.isEmpty)
      return QuestionBank.all.where((q) => q.subject == s).toList();
    return pool;
  }

  /// How many distinct questions the bank can offer for these topics.
  static int uniqueAvailable(String subject, Iterable<String> topics) =>
      _pool(subject, topics).length;

  /// Builds a draft exam. [difficulty] is 1 (easy) .. 3 (hard); 0 means mixed.
  /// Distinct bank questions are used first; when more are requested than the
  /// bank holds, questions repeat with their options shuffled.
  static Exam generate({
    required String id,
    required String title,
    required String classId,
    required String subject,
    required List<String> topics,
    required int count,
    int difficulty = 0,
    int marksPerQuestion = 1,
    int durationMinutes = 60,
    required String schoolName,
    DateTime? createdAt,
    int? seed,
  }) {
    final rng = Random(
      seed ?? DateTime.now().microsecondsSinceEpoch & 0x7fffffff,
    );
    final pool = _pool(subject, topics)..shuffle(rng);
    if (difficulty != 0) {
      // Stable sort: preferred difficulty first, then the nearest ones.
      final indexed = [for (var i = 0; i < pool.length; i++) (i, pool[i])];
      indexed.sort((a, b) {
        final da = (a.$2.difficulty - difficulty).abs();
        final db = (b.$2.difficulty - difficulty).abs();
        return da != db ? da.compareTo(db) : a.$1.compareTo(b.$1);
      });
      pool
        ..clear()
        ..addAll(indexed.map((e) => e.$2));
    }

    final unique = pool.take(count).toList();
    if (difficulty == 0) {
      // Easy to hard reads like a real paper.
      final idx = [for (var i = 0; i < unique.length; i++) (i, unique[i])];
      idx.sort((a, b) {
        final c = a.$2.difficulty.compareTo(b.$2.difficulty);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
      unique
        ..clear()
        ..addAll(idx.map((e) => e.$2));
    }

    final questions = <ExamQuestion>[];
    for (var i = 0; i < count; i++) {
      final src = i < unique.length ? unique[i] : pool[i % pool.length];
      var options = List<String>.of(src.options);
      var correct = src.correct;
      if (i >= pool.length) {
        // A repeat: shuffle the options so the key position differs.
        final order = List<int>.generate(options.length, (k) => k)
          ..shuffle(Random(i * 31 + 7));
        options = [for (final k in order) src.options[k]];
        correct = order.indexOf(src.correct);
      }
      questions.add(
        ExamQuestion(
          id: '${id}_q$i',
          topic: src.topic,
          text: src.text,
          options: options,
          correct: correct,
          marks: marksPerQuestion,
        ),
      );
    }

    return Exam(
      id: id,
      title: title,
      classId: classId,
      subject: bankSubject(subject),
      questions: questions,
      status: ExamStatus.draft,
      schoolName: schoolName,
      durationMinutes: durationMinutes,
      createdAt: createdAt ?? DateTime.now(),
    );
  }

  /// A question to swap in for [target]. Prefers same-topic questions that are
  /// not already in the exam, then any unused one, then anything different
  /// from [target]. [seed] lets repeated taps cycle through the candidates.
  /// Returns null when the bank has nothing else to offer.
  static ExamQuestion? replacement({
    required String subject,
    required List<ExamQuestion> existing,
    required ExamQuestion target,
    required String newId,
    int seed = 0,
  }) {
    final s = bankSubject(subject);
    final inExam = existing.map((e) => e.text).toSet();
    final all = QuestionBank.all.where((q) => q.subject == s).toList();
    var candidates = all
        .where((q) => !inExam.contains(q.text) && q.topic == target.topic)
        .toList();
    if (candidates.isEmpty) {
      candidates = all.where((q) => !inExam.contains(q.text)).toList();
    }
    if (candidates.isEmpty) {
      candidates = all.where((q) => q.text != target.text).toList();
    }
    if (candidates.isEmpty) return null;
    final pick = candidates[seed.abs() % candidates.length];
    return ExamQuestion(
      id: newId,
      topic: pick.topic,
      text: pick.text,
      options: List<String>.of(pick.options),
      correct: pick.correct,
      marks: target.marks,
    );
  }

  static ExamQuestion blank({
    required String id,
    required String topic,
    int marks = 1,
  }) => ExamQuestion(
    id: id,
    topic: topic,
    text: '',
    options: const ['', '', '', ''],
    correct: 0,
    marks: marks,
  );

  /// Whether a single question is ready for printing.
  static String? questionIssue(ExamQuestion q, int index) {
    final n = index + 1;
    if (q.text.trim().isEmpty) return 'Question $n needs question text.';
    final filled = q.options.where((o) => o.trim().isNotEmpty).length;
    if (filled < 2) return 'Question $n needs at least two answer options.';
    if (q.correct < 0 ||
        q.correct >= q.options.length ||
        q.options[q.correct].trim().isEmpty) {
      return 'Question $n needs a correct answer that is not blank.';
    }
    return null;
  }

  /// First problem that blocks the exam from moving to sets and OMR sheets.
  static ExamIssue? validate(Exam exam) {
    if (exam.questions.isEmpty) {
      return const ExamIssue(
        -1,
        'Add at least one question before continuing.',
      );
    }
    for (var i = 0; i < exam.questions.length; i++) {
      final msg = questionIssue(exam.questions[i], i);
      if (msg != null) return ExamIssue(i, msg);
    }
    return null;
  }

  /// Duplicates [exam] as a fresh draft with new ids and no submissions.
  static Exam duplicate(Exam exam, {required String id, DateTime? now}) {
    return Exam(
      id: id,
      title: '${exam.title} (copy)',
      classId: exam.classId,
      subject: exam.subject,
      questions: [
        for (var i = 0; i < exam.questions.length; i++)
          ExamQuestion(
            id: '${id}_q$i',
            topic: exam.questions[i].topic,
            text: exam.questions[i].text,
            options: List<String>.of(exam.questions[i].options),
            correct: exam.questions[i].correct,
            marks: exam.questions[i].marks,
          ),
      ],
      status: ExamStatus.draft,
      schoolName: exam.schoolName,
      durationMinutes: exam.durationMinutes,
      createdAt: now ?? DateTime.now(),
    );
  }
}
