import 'dart:math';

import '../../models/models.dart';
import 'question_bank_biology.dart';
import 'question_bank_cs.dart';
import 'question_bank_math.dart';
import 'question_bank_physics.dart';

/// Offline question bank used for MCQ practice, tests and exam generation.
class QuestionBank {
  QuestionBank._();

  static const List<String> subjects = [
    'Physics',
    'Mathematics',
    'Biology',
    'Computer Science',
  ];

  static List<String> topicsFor(String subject) =>
      {for (final q in all.where((q) => q.subject == subject)) q.topic}
          .toList();

  /// Returns up to [count] questions for [subject] (all subjects when null),
  /// optionally filtered by difficulty (1–3). If the pool is smaller than
  /// [count] it is cycled so the caller always gets what it asked for.
  static List<McqQuestion> pick({
    String? subject,
    int count = 10,
    int? difficulty,
    int seed = 0,
  }) {
    final pool = all
        .where((q) => subject == null || q.subject == subject)
        .toList();
    return pickFrom(
      pool.isEmpty ? all.toList() : pool,
      count: count,
      difficulty: difficulty,
      seed: seed,
    );
  }

  /// Like [pick], but from a pool the caller assembled (for example the bank
  /// plus questions from the student's saved quizzes). An empty pool gives an
  /// empty list.
  static List<McqQuestion> pickFrom(
    List<McqQuestion> source, {
    int count = 10,
    int? difficulty,
    int seed = 0,
  }) {
    var pool = [...source];
    if (pool.isEmpty) return const [];
    if (difficulty != null) {
      final filtered = pool.where((q) => q.difficulty == difficulty).toList();
      // Fall back to the whole subject if a difficulty has too few questions.
      if (filtered.length >= 3) pool = filtered;
    }
    pool.shuffle(_Rng(seed));
    final out = <McqQuestion>[];
    for (var i = 0; i < count; i++) {
      out.add(pool[i % pool.length]);
    }
    return out;
  }

  static const List<McqQuestion> all = [
    // ── Physics ──
    McqQuestion(
      id: 'p1',
      subject: 'Physics',
      topic: 'Waves',
      difficulty: 1,
      text: 'What is the SI unit of frequency?',
      options: ['Hertz (Hz)', 'Watt (W)', 'Pascal (Pa)', 'Joule (J)'],
      correct: 0,
      explanation: 'Frequency counts cycles per second, and one cycle per second is one hertz.',
    ),
    McqQuestion(
      id: 'p2',
      subject: 'Physics',
      topic: 'Waves',
      difficulty: 2,
      text: 'A wave has a frequency of 50 Hz and a wavelength of 6 m. What is its speed?',
      options: ['8.3 m/s', '56 m/s', '300 m/s', '600 m/s'],
      correct: 2,
      explanation: 'v = f λ = 50 × 6 = 300 m/s.',
    ),
    McqQuestion(
      id: 'p3',
      subject: 'Physics',
      topic: 'Waves',
      difficulty: 2,
      text: 'Which property of a sound wave determines its pitch?',
      options: ['Amplitude', 'Frequency', 'Speed', 'Phase'],
      correct: 1,
      explanation: 'Higher frequency is heard as a higher pitch; amplitude sets loudness.',
    ),
    McqQuestion(
      id: 'p4',
      subject: 'Physics',
      topic: 'Mechanics',
      difficulty: 1,
      text: 'Which law states that force equals mass times acceleration?',
      options: [
        "Newton's first law",
        "Newton's second law",
        "Newton's third law",
        "Hooke's law",
      ],
      correct: 1,
      explanation: "Newton's second law: F = ma.",
    ),
    McqQuestion(
      id: 'p5',
      subject: 'Physics',
      topic: 'Mechanics',
      difficulty: 2,
      text: 'A 2 kg object accelerates at 3 m/s². What net force acts on it?',
      options: ['1.5 N', '5 N', '6 N', '9 N'],
      correct: 2,
      explanation: 'F = ma = 2 × 3 = 6 N.',
    ),
    McqQuestion(
      id: 'p6',
      subject: 'Physics',
      topic: 'Mechanics',
      difficulty: 3,
      text: 'A ball is dropped from rest. Ignoring air resistance, how far does it fall in 3 s? (g = 10 m/s²)',
      options: ['15 m', '30 m', '45 m', '90 m'],
      correct: 2,
      explanation: 's = ½ g t² = ½ × 10 × 9 = 45 m.',
    ),
    McqQuestion(
      id: 'p7',
      subject: 'Physics',
      topic: 'Electricity',
      difficulty: 2,
      text: 'A 12 V battery drives a current of 3 A through a resistor. What is its resistance?',
      options: ['0.25 Ω', '4 Ω', '9 Ω', '36 Ω'],
      correct: 1,
      explanation: 'Ohm’s law: R = V / I = 12 / 3 = 4 Ω.',
    ),
    McqQuestion(
      id: 'p8',
      subject: 'Physics',
      topic: 'Energy',
      difficulty: 3,
      text: 'A 4 kg mass moves at 5 m/s. What is its kinetic energy?',
      options: ['20 J', '50 J', '100 J', '200 J'],
      correct: 1,
      explanation: 'KE = ½ m v² = ½ × 4 × 25 = 50 J.',
    ),
    // ── Mathematics ──
    McqQuestion(
      id: 'm1',
      subject: 'Mathematics',
      topic: 'Algebra',
      difficulty: 1,
      text: 'Solve for x: 2x + 6 = 14',
      options: ['x = 3', 'x = 4', 'x = 8', 'x = 10'],
      correct: 1,
      explanation:
          'Subtract 6 from both sides to get 2x = 8, then divide by 2: x = 4.',
    ),
    McqQuestion(
      id: 'm2',
      subject: 'Mathematics',
      topic: 'Algebra',
      difficulty: 2,
      text: 'What are the roots of x² − 5x + 6 = 0?',
      options: ['1 and 6', '2 and 3', '−2 and −3', '−1 and 6'],
      correct: 1,
      explanation: 'Factor as (x − 2)(x − 3) = 0, so x = 2 or x = 3.',
    ),
    McqQuestion(
      id: 'm3',
      subject: 'Mathematics',
      topic: 'Calculus',
      difficulty: 2,
      text: 'What is the derivative of x³?',
      options: ['x²', '3x', '3x²', 'x³/3'],
      correct: 2,
      explanation: 'Power rule: d/dx xⁿ = n xⁿ⁻¹, giving 3x².',
    ),
    McqQuestion(
      id: 'm4',
      subject: 'Mathematics',
      topic: 'Calculus',
      difficulty: 3,
      text: 'Evaluate the integral of 2x from 0 to 3.',
      options: ['3', '6', '9', '18'],
      correct: 2,
      explanation: 'The antiderivative is x², so the value is 3² − 0² = 9.',
    ),
    McqQuestion(
      id: 'm5',
      subject: 'Mathematics',
      topic: 'Geometry',
      difficulty: 1,
      text: 'What is the area of a circle with radius 3? (use π ≈ 3.14)',
      options: ['9.42', '18.84', '28.26', '56.52'],
      correct: 2,
      explanation: 'A = π r² = 3.14 × 9 = 28.26.',
    ),
    McqQuestion(
      id: 'm6',
      subject: 'Mathematics',
      topic: 'Geometry',
      difficulty: 2,
      text: 'A right triangle has legs 6 and 8. How long is the hypotenuse?',
      options: ['10', '12', '14', '48'],
      correct: 0,
      explanation: 'Pythagoras: √(36 + 64) = √100 = 10.',
    ),
    // ── Biology ──
    McqQuestion(
      id: 'b1',
      subject: 'Biology',
      topic: 'Cells',
      difficulty: 1,
      text: 'Which organelle is the main site of ATP production?',
      options: ['Nucleus', 'Ribosome', 'Mitochondrion', 'Golgi apparatus'],
      correct: 2,
      explanation: 'Mitochondria carry out aerobic respiration and produce most of the cell’s ATP.',
    ),
    McqQuestion(
      id: 'b2',
      subject: 'Biology',
      topic: 'Cells',
      difficulty: 2,
      text: 'Which structure controls what enters and leaves a cell?',
      options: ['Cell wall', 'Cell membrane', 'Cytoplasm', 'Vacuole'],
      correct: 1,
      explanation:
          'The selectively permeable cell membrane regulates transport.',
    ),
    McqQuestion(
      id: 'b3',
      subject: 'Biology',
      topic: 'Genetics',
      difficulty: 2,
      text: 'A cross between two heterozygous (Aa × Aa) parents gives what genotype ratio?',
      options: ['1 AA : 2 Aa : 1 aa', '3 AA : 1 aa', '1 Aa : 1 aa', 'All Aa'],
      correct: 0,
      explanation: 'The Punnett square yields 25% AA, 50% Aa and 25% aa.',
    ),
    McqQuestion(
      id: 'b4',
      subject: 'Biology',
      topic: 'Photosynthesis',
      difficulty: 2,
      text: 'Which gas is released as a by-product of photosynthesis?',
      options: ['Carbon dioxide', 'Nitrogen', 'Oxygen', 'Hydrogen'],
      correct: 2,
      explanation: 'Water is split in the light reactions, releasing oxygen.',
    ),
    McqQuestion(
      id: 'b5',
      subject: 'Biology',
      topic: 'Genetics',
      difficulty: 3,
      text: 'During which phase of mitosis do sister chromatids separate?',
      options: ['Prophase', 'Metaphase', 'Anaphase', 'Telophase'],
      correct: 2,
      explanation:
          'In anaphase the spindle pulls sister chromatids to opposite poles.',
    ),
    // ── Computer Science ──
    McqQuestion(
      id: 'c1',
      subject: 'Computer Science',
      topic: 'Algorithms',
      difficulty: 1,
      text: 'What is the worst-case time complexity of binary search?',
      options: ['O(1)', 'O(log n)', 'O(n)', 'O(n²)'],
      correct: 1,
      explanation:
          'Each step halves the search space, so it takes about log₂ n steps.',
    ),
    McqQuestion(
      id: 'c2',
      subject: 'Computer Science',
      topic: 'Data Structures',
      difficulty: 1,
      text: 'Which data structure follows last-in, first-out order?',
      options: ['Queue', 'Stack', 'Linked list', 'Heap'],
      correct: 1,
      explanation: 'A stack pops the most recently pushed element first.',
    ),
    McqQuestion(
      id: 'c3',
      subject: 'Computer Science',
      topic: 'Algorithms',
      difficulty: 2,
      text: 'Which sorting algorithm has an average time complexity of O(n log n)?',
      options: [
        'Bubble sort',
        'Insertion sort',
        'Merge sort',
        'Selection sort',
      ],
      correct: 2,
      explanation: 'Merge sort splits the list log n times and merges n items per level.',
    ),
    McqQuestion(
      id: 'c4',
      subject: 'Computer Science',
      topic: 'Data Structures',
      difficulty: 3,
      text: 'What is the average time to look up a key in a well-sized hash table?',
      options: ['O(1)', 'O(log n)', 'O(n)', 'O(n log n)'],
      correct: 0,
      explanation:
          'Hashing jumps straight to a bucket, so lookups are O(1) on average.',
    ),
    McqQuestion(
      id: 'c5',
      subject: 'Computer Science',
      topic: 'Binary',
      difficulty: 2,
      text: 'What is binary 1011 in decimal?',
      options: ['9', '10', '11', '13'],
      correct: 2,
      explanation: '1×8 + 0×4 + 1×2 + 1×1 = 11.',
    ),
    // ── Expanded per-subject banks ──
    ...physicsQuestions,
    ...mathQuestions,
    ...biologyQuestions,
    ...csQuestions,
  ];
}

/// Tiny deterministic RNG so shuffles are repeatable in tests.
class _Rng implements Random {
  int _s;
  _Rng(int seed)
    : _s = seed == 0
          ? DateTime.now().microsecondsSinceEpoch & 0x7fffffff
          : seed;

  @override
  int nextInt(int max) {
    _s = (_s * 1103515245 + 12345) & 0x7fffffff;
    return _s % max;
  }

  @override
  bool nextBool() => nextInt(2) == 1;

  @override
  double nextDouble() => nextInt(1 << 20) / (1 << 20);
}
