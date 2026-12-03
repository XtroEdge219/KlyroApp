import '../../models/models.dart';

/// One question as it appears on a particular printed set.
class SetQuestion {
  /// Index of the question in the original (Set A) order.
  final int sourceIndex;

  /// Option indexes of the original question in the order printed on this set:
  /// `optionOrder[displayPosition] == originalOptionIndex`.
  final List<int> optionOrder;

  /// The question with its options re-ordered for this set.
  final ExamQuestion question;

  const SetQuestion({
    required this.sourceIndex,
    required this.optionOrder,
    required this.question,
  });

  /// Printed position of the correct option (0 = A).
  int get correctDisplay => question.correct;

  /// Maps a bubble the student filled on this set back to the original option.
  int toOriginalOption(int displayOption) => optionOrder[displayOption];

  /// Maps an original option to the bubble position on this set.
  int toDisplayOption(int originalOption) =>
      optionOrder.indexOf(originalOption);
}

/// A fully resolved paper (Set A, B or C) for an exam.
class SetLayout {
  final int setIndex;
  final String letter;
  final String examId;
  final List<SetQuestion> questions;

  const SetLayout({
    required this.setIndex,
    required this.letter,
    required this.examId,
    required this.questions,
  });

  int get length => questions.length;

  /// Order in which the original questions appear on this set.
  List<int> get questionOrder => [for (final q in questions) q.sourceIndex];

  /// Printed answer key, one letter per printed question.
  List<String> get answerKey => [
    for (final q in questions) ExamSets.optionLetter(q.correctDisplay),
  ];

  /// Text encoded in the paper's QR block.
  String get qrPayload => '$examId:$letter';

  /// Converts bubbles read from this sheet (printed order, printed options)
  /// into the canonical Set A answer list used by [Submission.answers].
  List<int?> toCanonicalAnswers(List<int?> sheetMarks) {
    final out = List<int?>.filled(questions.length, null);
    for (var p = 0; p < questions.length; p++) {
      final mark = p < sheetMarks.length ? sheetMarks[p] : null;
      out[questions[p].sourceIndex] = mark == null
          ? null
          : questions[p].toOriginalOption(mark);
    }
    return out;
  }

  /// Converts canonical Set A answers into what would be bubbled on this sheet.
  List<int?> fromCanonicalAnswers(List<int?> canonical) {
    return [
      for (final q in questions)
        q.sourceIndex < canonical.length && canonical[q.sourceIndex] != null
            ? q.toDisplayOption(canonical[q.sourceIndex]!)
            : null,
    ];
  }
}

/// Deterministic exam sets (A/B/C), pseudo-QR codes and a simulated scanner.
///
/// Everything here is pure: the same exam always yields the same papers, the
/// same QR pattern and the same simulated scan results.
class ExamSets {
  ExamSets._();

  static const List<String> letters = ['A', 'B', 'C'];
  static const String _optionLetters = 'ABCDEFGH';

  static String optionLetter(int index) =>
      index >= 0 && index < _optionLetters.length ? _optionLetters[index] : '?';

  static String setLetter(int setIndex) => letters[setIndex % letters.length];

  /// Display names for the roster-less simulated scan.
  static const List<String> sampleNames = [
    'Aisha Khan',
    'Ben Carter',
    'Chloe Nguyen',
    'Daniel Okafor',
    'Elena Rossi',
    'Farhan Ali',
    'Grace Kim',
    'Hassan Raza',
    'Isabel Moreno',
    'Jonas Weber',
    'Kavya Iyer',
    'Liam Murphy',
    'Maya Patel',
    'Nikolai Petrov',
    'Olivia Brown',
    'Priya Sharma',
    'Quentin Dubois',
    'Rania Haddad',
    'Samuel Adeyemi',
    'Tara Singh',
    'Umar Farooq',
    'Valentina Cruz',
    'Wei Zhang',
    'Zainab Malik',
  ];

  // ───────────────────────── Seeded randomness ─────────────────────────

  /// 32-bit djb2-style hash (web safe: only shifts, xor and masking).
  static int hash(String input) {
    var h = 5381;
    for (final c in input.codeUnits) {
      h = (((h << 5) + h) ^ c) & 0xFFFFFFFF;
    }
    // Final avalanche so similar strings diverge.
    h ^= h >> 15;
    h = (h * 31) & 0xFFFFFFFF;
    h ^= h >> 13;
    return h == 0 ? 0x9E3779B9 & 0xFFFFFFFF : h;
  }

  static _Rng _rng(String seed) => _Rng(hash(seed));

  static List<int> _shuffled(int n, _Rng rng) {
    final list = List<int>.generate(n, (i) => i);
    for (var i = n - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final t = list[i];
      list[i] = list[j];
      list[j] = t;
    }
    return list;
  }

  static bool _isIdentity(List<int> p) {
    for (var i = 0; i < p.length; i++) {
      if (p[i] != i) return false;
    }
    return true;
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Question order for [setIndex]; Set A is the identity. Sets B and C are
  /// always different from A (and from each other) when there are 2+ questions.
  static List<int> questionOrder(String examId, int setIndex, int count) {
    if (setIndex <= 0 || count < 2) return List<int>.generate(count, (i) => i);
    final taken = <List<int>>[
      List<int>.generate(count, (i) => i),
      if (setIndex >= 2) questionOrder(examId, 1, count),
    ];
    for (var salt = 0; salt < 24; salt++) {
      final p = _shuffled(
        count,
        _rng('$examId|q|${setLetter(setIndex)}|$salt'),
      );
      if (!taken.any((t) => _same(t, p))) return p;
    }
    // Guaranteed fallback: rotate.
    return List<int>.generate(count, (i) => (i + setIndex) % count);
  }

  static List<int> _optionOrder(
    String examId,
    int setIndex,
    int qIndex,
    int optionCount,
  ) {
    if (setIndex <= 0 || optionCount < 2) {
      return List<int>.generate(optionCount, (i) => i);
    }
    final p = _shuffled(
      optionCount,
      _rng('$examId|o|${setLetter(setIndex)}|$qIndex'),
    );
    if (_isIdentity(p)) {
      // Keep sets B/C visibly different from A for every question.
      return List<int>.generate(
        optionCount,
        (i) => (i + setIndex) % optionCount,
      );
    }
    return p;
  }

  /// Builds the paper for [setIndex] (0 = A, 1 = B, 2 = C).
  static SetLayout layout(Exam exam, int setIndex) {
    final order = questionOrder(exam.id, setIndex, exam.questions.length);
    final qs = <SetQuestion>[];
    for (final src in order) {
      final q = exam.questions[src];
      final opts = _optionOrder(exam.id, setIndex, src, q.options.length);
      final newCorrect = opts.indexOf(q.correct);
      qs.add(
        SetQuestion(
          sourceIndex: src,
          optionOrder: opts,
          question: q.copyWith(
            options: [for (final o in opts) q.options[o]],
            correct: newCorrect < 0 ? q.correct : newCorrect,
          ),
        ),
      );
    }
    return SetLayout(
      setIndex: setIndex,
      letter: setLetter(setIndex),
      examId: exam.id,
      questions: qs,
    );
  }

  static List<SetLayout> allLayouts(Exam exam) => [
    for (var i = 0; i < letters.length; i++) layout(exam, i),
  ];

  // ───────────────────────── Pseudo QR ─────────────────────────

  /// Deterministic QR-looking matrix (finder patterns in three corners and
  /// hashed data modules). It is a visual stand-in, not a scannable code.
  static List<List<bool>> qrMatrix(String payload, {int size = 25}) {
    final m = List.generate(size, (_) => List<bool>.filled(size, false));
    final reserved = List.generate(size, (_) => List<bool>.filled(size, false));

    void finder(int r0, int c0) {
      for (var r = -1; r <= 7; r++) {
        for (var c = -1; c <= 7; c++) {
          final rr = r0 + r;
          final cc = c0 + c;
          if (rr < 0 || cc < 0 || rr >= size || cc >= size) continue;
          reserved[rr][cc] = true;
          final inside = r >= 0 && r <= 6 && c >= 0 && c <= 6;
          if (!inside) continue;
          final ring = r == 0 || r == 6 || c == 0 || c == 6;
          final core = r >= 2 && r <= 4 && c >= 2 && c <= 4;
          m[rr][cc] = ring || core;
        }
      }
    }

    finder(0, 0);
    finder(0, size - 7);
    finder(size - 7, 0);

    // Timing pattern.
    for (var i = 8; i < size - 8; i++) {
      reserved[6][i] = true;
      reserved[i][6] = true;
      m[6][i] = i.isEven;
      m[i][6] = i.isEven;
    }

    final rng = _rng('qr|$payload');
    for (var r = 0; r < size; r++) {
      for (var c = 0; c < size; c++) {
        if (reserved[r][c]) continue;
        m[r][c] = rng.nextInt(100) < 48;
      }
    }
    return m;
  }

  // ───────────────────────── Simulated scan ─────────────────────────

  /// Short notes the scanner attaches to ambiguous marks.
  static const List<String> scanNotes = [
    'Double mark detected',
    'Faint mark, low confidence',
    'Erasure smudge detected',
  ];

  /// Note shown for a flagged question (deterministic per paper + question).
  static String scanNote(String submissionId, int questionIndex) =>
      scanNotes[hash('$submissionId|$questionIndex') % scanNotes.length];

  /// Which printed set a simulated paper was sat on.
  static int setOfPaper(int paperIndex) => paperIndex % letters.length;

  /// Generates one scanned [Submission] per name. Answers are stored in Set A
  /// order, converted from what was bubbled on each student's own set.
  /// A handful of papers carry ambiguous marks flagged for review.
  static List<Submission> simulateScan(Exam exam, List<String> studentNames) {
    final names = studentNames.isEmpty
        ? sampleNames.take(24).toList()
        : studentNames;
    final layouts = allLayouts(exam);
    final n = exam.questions.length;
    final out = <Submission>[];
    var flaggedPapers = 0;
    for (var i = 0; i < names.length; i++) {
      final id = '${exam.id}_scan_$i';
      final rng = _rng('scan|${exam.id}|$i|${names[i]}');
      final layout = layouts[setOfPaper(i)];
      final skill = 0.42 + rng.nextInt(100) / 100 * 0.52; // 0.42 .. 0.94
      final marks = <int?>[];
      for (var p = 0; p < n; p++) {
        final q = layout.questions[p].question;
        final roll = rng.nextInt(1000) / 1000;
        if (roll > 0.975) {
          marks.add(null); // left blank
        } else if (rng.nextInt(1000) / 1000 < skill) {
          marks.add(q.correct);
        } else {
          final wrong = [
            for (var o = 0; o < q.options.length; o++)
              if (o != q.correct) o,
          ];
          marks.add(
            wrong.isEmpty ? q.correct : wrong[rng.nextInt(wrong.length)],
          );
        }
      }
      final answers = layout.toCanonicalAnswers(marks);

      final flagged = <int>{};
      final wantsFlag =
          n > 0 &&
          (rng.nextInt(100) < 16 ||
              // Guarantee a few ambiguous papers even for tiny rosters.
              (i == 1 && flaggedPapers == 0) ||
              (i == 4 && flaggedPapers < 2));
      if (wantsFlag) {
        flaggedPapers++;
        final count = 1 + rng.nextInt(n >= 10 ? 3 : 2);
        for (var k = 0; k < count; k++) {
          flagged.add(rng.nextInt(n));
        }
      }
      out.add(
        Submission(
          id: id,
          studentName: names[i],
          answers: answers,
          flagged: flagged,
        ),
      );
    }
    return out;
  }
}

/// xorshift32 generator.
class _Rng {
  int _s;
  _Rng(int seed)
    : _s = (seed & 0xFFFFFFFF) == 0 ? 0x1234567 : seed & 0xFFFFFFFF {
    for (var i = 0; i < 4; i++) {
      _next();
    }
  }

  int _next() {
    var x = _s;
    x ^= (x << 13) & 0xFFFFFFFF;
    x ^= x >> 17;
    x ^= (x << 5) & 0xFFFFFFFF;
    _s = x & 0xFFFFFFFF;
    return _s;
  }

  /// Uniform-ish integer in [0, max).
  int nextInt(int max) => max <= 1 ? 0 : _next() % max;
}
