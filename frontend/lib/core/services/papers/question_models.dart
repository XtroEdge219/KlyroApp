/// Questions of every type (MCQ, short, long) shared by the student question
/// sets and the teacher question papers and question bank.
library;

enum QuestionType { mcq, short, long }

extension QuestionTypeText on QuestionType {
  /// Singular, for one question ("Short question").
  String get label => switch (this) {
    QuestionType.mcq => 'MCQ',
    QuestionType.short => 'Short question',
    QuestionType.long => 'Long question',
  };

  /// Section heading ("Short questions").
  String get sectionTitle => switch (this) {
    QuestionType.mcq => 'Multiple choice questions',
    QuestionType.short => 'Short questions',
    QuestionType.long => 'Long questions',
  };

  /// Compact tab / chip label.
  String get shortLabel => switch (this) {
    QuestionType.mcq => 'MCQs',
    QuestionType.short => 'Short',
    QuestionType.long => 'Long',
  };

  /// Marks a new question of this type starts with.
  int get defaultMarks => switch (this) {
    QuestionType.mcq => 1,
    QuestionType.short => 2,
    QuestionType.long => 5,
  };

  static QuestionType parse(Object? raw) => switch (raw) {
    'short' => QuestionType.short,
    'long' => QuestionType.long,
    _ => QuestionType.mcq,
  };
}

String difficultyName(int d) => switch (d) {
  1 => 'Easy',
  3 => 'Hard',
  _ => 'Medium',
};

/// Accepts 1-3, "easy"/"medium"/"hard" and anything in between.
int parseDifficulty(Object? raw, {int fallback = 2}) {
  if (raw is num) return raw.round().clamp(1, 3);
  final s = raw?.toString().trim().toLowerCase() ?? '';
  if (s.startsWith('e')) return 1;
  if (s.startsWith('h') || s.startsWith('d')) return 3;
  if (s.startsWith('m')) return 2;
  return int.tryParse(s)?.clamp(1, 3) ?? fallback;
}

/// One question. MCQs carry [options] and [correct]; short and long questions
/// carry a model [answer] once it has been written (by AI or the teacher).
class QuestionItem {
  final String id;
  final QuestionType type;
  final String text;
  final List<String> options;
  final int correct;

  /// Model answer (short / long). Empty until solved.
  final String answer;

  /// Why the MCQ answer is right, or marking notes.
  final String explanation;
  final String subject;
  final String chapter;
  final String topic;

  /// 1 easy, 2 medium, 3 hard.
  final int difficulty;
  final int marks;

  /// Written by AI (as opposed to typed by the teacher).
  final bool fromAi;

  /// Which part of the source text the question came from (-1: none). The AI
  /// answers it with that part as context.
  final int chunk;

  const QuestionItem({
    required this.id,
    required this.type,
    required this.text,
    this.options = const [],
    this.correct = 0,
    this.answer = '',
    this.explanation = '',
    this.subject = '',
    this.chapter = '',
    this.topic = '',
    this.difficulty = 2,
    int? marks,
    this.fromAi = false,
    this.chunk = -1,
  }) : marks = marks ?? 0;

  bool get isMcq => type == QuestionType.mcq;

  /// Marks, never zero (an old row without marks gets the type's default).
  int get effectiveMarks => marks > 0 ? marks : type.defaultMarks;

  /// Whether the answer key has something for this question.
  bool get hasAnswer => isMcq || answer.trim().isNotEmpty;

  String get correctOption =>
      isMcq && correct >= 0 && correct < options.length ? options[correct] : '';

  QuestionItem copyWith({
    String? id,
    QuestionType? type,
    String? text,
    List<String>? options,
    int? correct,
    String? answer,
    String? explanation,
    String? subject,
    String? chapter,
    String? topic,
    int? difficulty,
    int? marks,
    bool? fromAi,
    int? chunk,
  }) => QuestionItem(
    id: id ?? this.id,
    type: type ?? this.type,
    text: text ?? this.text,
    options: options ?? this.options,
    correct: correct ?? this.correct,
    answer: answer ?? this.answer,
    explanation: explanation ?? this.explanation,
    subject: subject ?? this.subject,
    chapter: chapter ?? this.chapter,
    topic: topic ?? this.topic,
    difficulty: difficulty ?? this.difficulty,
    marks: marks ?? this.marks,
    fromAi: fromAi ?? this.fromAi,
    chunk: chunk ?? this.chunk,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    'text': text,
    if (isMcq) 'options': options,
    if (isMcq) 'correct': correct,
    if (answer.isNotEmpty) 'answer': answer,
    if (explanation.isNotEmpty) 'explanation': explanation,
    if (subject.isNotEmpty) 'subject': subject,
    if (chapter.isNotEmpty) 'chapter': chapter,
    if (topic.isNotEmpty) 'topic': topic,
    'difficulty': difficulty,
    'marks': effectiveMarks,
    if (fromAi) 'fromAi': true,
    if (chunk >= 0) 'chunk': chunk,
  };

  factory QuestionItem.fromJson(Map<String, Object?> j) {
    final type = QuestionTypeText.parse(j['type']);
    return QuestionItem(
      id: j['id']?.toString() ?? '',
      type: type,
      text: j['text']?.toString() ?? '',
      options: [for (final o in (j['options'] as List?) ?? const []) '$o'],
      correct: (j['correct'] as num?)?.toInt() ?? 0,
      answer: j['answer']?.toString() ?? '',
      explanation: j['explanation']?.toString() ?? '',
      subject: j['subject']?.toString() ?? '',
      chapter: j['chapter']?.toString() ?? '',
      topic: j['topic']?.toString() ?? '',
      difficulty: parseDifficulty(j['difficulty']),
      marks: (j['marks'] as num?)?.toInt(),
      // The bank stores where a question came from as `origin`.
      fromAi: j['fromAi'] == true || j['origin'] == 'ai',
      chunk: (j['chunk'] as num?)?.toInt() ?? -1,
    );
  }

  /// Row shape of `/api/bank/:id`.
  Map<String, Object?> toBankJson() => {
    'type': type.name,
    'text': text,
    'options': isMcq ? options : const <String>[],
    'correct': isMcq ? correct : 0,
    'answer': answer,
    'explanation': explanation,
    'subject': subject,
    'chapter': chapter,
    'topic': topic,
    'difficulty': difficulty,
    'marks': effectiveMarks,
    'origin': fromAi ? 'ai' : 'manual',
  };
}

/// Items of [type], in order.
List<QuestionItem> ofType(Iterable<QuestionItem> items, QuestionType type) => [
  for (final q in items)
    if (q.type == type) q,
];

/// "12 MCQs · 8 short · 3 long" (types with none are left out).
String questionMixLabel(Iterable<QuestionItem> items) {
  final m = ofType(items, QuestionType.mcq).length;
  final s = ofType(items, QuestionType.short).length;
  final l = ofType(items, QuestionType.long).length;
  return [
    if (m > 0) '$m MCQ${m == 1 ? '' : 's'}',
    if (s > 0) '$s short',
    if (l > 0) '$l long',
  ].join(' · ');
}

/// What a student wrote or picked for one question.
class StudentAnswer {
  final int? choice;
  final String text;
  const StudentAnswer({this.choice, this.text = ''});

  bool get isEmpty => choice == null && text.trim().isEmpty;

  Map<String, Object?> toJson() => {
    'choice': ?choice,
    if (text.isNotEmpty) 'text': text,
  };

  factory StudentAnswer.fromJson(Map<String, Object?> j) => StudentAnswer(
    choice: (j['choice'] as num?)?.toInt(),
    text: j['text']?.toString() ?? '',
  );
}

/// The AI's (or teacher's) marking of one written answer.
class AnswerMark {
  final double marks;
  final int max;
  final String feedback;
  const AnswerMark({required this.marks, required this.max, this.feedback = ''});

  double get fraction => max <= 0 ? 0 : (marks / max).clamp(0.0, 1.0);

  AnswerMark copyWith({double? marks, String? feedback}) => AnswerMark(
    marks: marks ?? this.marks,
    max: max,
    feedback: feedback ?? this.feedback,
  );

  Map<String, Object?> toJson() => {
    'marks': marks,
    'max': max,
    if (feedback.isNotEmpty) 'feedback': feedback,
  };

  factory AnswerMark.fromJson(Map<String, Object?> j) => AnswerMark(
    marks: (j['marks'] as num?)?.toDouble() ?? 0,
    max: (j['max'] as num?)?.toInt() ?? 0,
    feedback: j['feedback']?.toString() ?? '',
  );
}

/// "3", "2.5" (marks are whole or half).
String formatMarks(double m) =>
    m == m.roundToDouble() ? '${m.round()}' : m.toStringAsFixed(1);

enum SolveMode { none, ai, manual }

/// A student's questions from their own pages, with the AI's answers and
/// (after "Solve manually") their own answers and how they were marked.
class QuestionSet {
  final String id;
  final String title;
  final String subject;
  final List<String> sourceNames;

  /// Text the questions were written from (capped), so the AI can answer them
  /// from the same material later.
  final String sourceText;
  final List<QuestionItem> items;
  final SolveMode mode;
  final Map<String, StudentAnswer> studentAnswers;
  final Map<String, AnswerMark> evaluation;
  final DateTime? submittedAt;
  final DateTime createdAt;

  const QuestionSet({
    required this.id,
    required this.title,
    this.subject = '',
    this.sourceNames = const [],
    this.sourceText = '',
    required this.items,
    this.mode = SolveMode.none,
    this.studentAnswers = const {},
    this.evaluation = const {},
    this.submittedAt,
    required this.createdAt,
  });

  List<QuestionItem> get mcqs => ofType(items, QuestionType.mcq);
  List<QuestionItem> get shorts => ofType(items, QuestionType.short);
  List<QuestionItem> get longs => ofType(items, QuestionType.long);

  /// Every question has an AI answer (MCQs always do).
  bool get fullySolved => items.every((q) => q.hasAnswer);

  bool get submitted => submittedAt != null;

  int get totalMarks => items.fold(0, (s, q) => s + q.effectiveMarks);

  /// Marks scored so far: MCQs are checked here, written answers use
  /// [evaluation] (unmarked ones count as 0).
  double get scoredMarks {
    var total = 0.0;
    for (final q in items) {
      final a = studentAnswers[q.id];
      if (q.isMcq) {
        if (a?.choice == q.correct) total += q.effectiveMarks;
      } else {
        total += evaluation[q.id]?.marks ?? 0;
      }
    }
    return total;
  }

  int get answeredCount =>
      items.where((q) => !(studentAnswers[q.id]?.isEmpty ?? true)).length;

  QuestionSet copyWith({
    String? title,
    String? subject,
    List<QuestionItem>? items,
    SolveMode? mode,
    Map<String, StudentAnswer>? studentAnswers,
    Map<String, AnswerMark>? evaluation,
    DateTime? submittedAt,
    bool clearSubmitted = false,
  }) => QuestionSet(
    id: id,
    title: title ?? this.title,
    subject: subject ?? this.subject,
    sourceNames: sourceNames,
    sourceText: sourceText,
    items: items ?? this.items,
    mode: mode ?? this.mode,
    studentAnswers: studentAnswers ?? this.studentAnswers,
    evaluation: evaluation ?? this.evaluation,
    submittedAt: clearSubmitted ? null : submittedAt ?? this.submittedAt,
    createdAt: createdAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'subject': subject,
    'sourceNames': sourceNames,
    'sourceText': sourceText,
    'items': [for (final q in items) q.toJson()],
    'mode': mode.name,
    'studentAnswers': {
      for (final e in studentAnswers.entries) e.key: e.value.toJson(),
    },
    'evaluation': {for (final e in evaluation.entries) e.key: e.value.toJson()},
    'submittedAt': submittedAt?.toUtc().toIso8601String(),
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory QuestionSet.fromJson(Map<String, Object?> j) {
    Map<String, Object?> map(Object? v) =>
        v is Map ? v.cast<String, Object?>() : const {};
    return QuestionSet(
      id: j['id']?.toString() ?? '',
      title: j['title']?.toString() ?? 'Questions',
      subject: j['subject']?.toString() ?? '',
      sourceNames: [for (final n in (j['sourceNames'] as List?) ?? const []) '$n'],
      sourceText: j['sourceText']?.toString() ?? '',
      items: [
        for (final e in (j['items'] as List?) ?? const [])
          if (e is Map) QuestionItem.fromJson(e.cast<String, Object?>()),
      ],
      mode: SolveMode.values.firstWhere(
        (m) => m.name == j['mode'],
        orElse: () => SolveMode.none,
      ),
      studentAnswers: {
        for (final e in map(j['studentAnswers']).entries)
          if (e.value is Map)
            e.key: StudentAnswer.fromJson(
              (e.value! as Map).cast<String, Object?>(),
            ),
      },
      evaluation: {
        for (final e in map(j['evaluation']).entries)
          if (e.value is Map)
            e.key: AnswerMark.fromJson((e.value! as Map).cast<String, Object?>()),
      },
      submittedAt: DateTime.tryParse(j['submittedAt']?.toString() ?? ''),
      createdAt:
          DateTime.tryParse(j['createdAt']?.toString() ?? '')?.toLocal() ??
          DateTime.now(),
    );
  }
}

enum PaperStatus { draft, ready }

/// A teacher's question paper: header details plus MCQ, short and long
/// sections (the order of [items] within each type is the paper's order).
class QuestionPaper {
  final String id;
  final String title;
  final String subject;
  final String grade;
  final String chapter;
  final String schoolName;
  final int durationMinutes;
  final String instructions;
  final List<QuestionItem> items;
  final PaperStatus status;
  final DateTime createdAt;

  const QuestionPaper({
    required this.id,
    required this.title,
    this.subject = '',
    this.grade = '',
    this.chapter = '',
    this.schoolName = '',
    this.durationMinutes = 60,
    this.instructions = '',
    this.items = const [],
    this.status = PaperStatus.draft,
    required this.createdAt,
  });

  static const defaultInstructions =
      'Answer all questions. Write clearly and show your working where needed. '
      'Marks for each question are shown in brackets.';

  int get totalMarks => items.fold(0, (s, q) => s + q.effectiveMarks);

  int marksOf(QuestionType t) =>
      ofType(items, t).fold(0, (s, q) => s + q.effectiveMarks);

  /// Types that have at least one question, in paper order (A, B, C).
  List<QuestionType> get sections => [
    for (final t in QuestionType.values)
      if (items.any((q) => q.type == t)) t,
  ];

  QuestionPaper copyWith({
    String? title,
    String? subject,
    String? grade,
    String? chapter,
    String? schoolName,
    int? durationMinutes,
    String? instructions,
    List<QuestionItem>? items,
    PaperStatus? status,
  }) => QuestionPaper(
    id: id,
    title: title ?? this.title,
    subject: subject ?? this.subject,
    grade: grade ?? this.grade,
    chapter: chapter ?? this.chapter,
    schoolName: schoolName ?? this.schoolName,
    durationMinutes: durationMinutes ?? this.durationMinutes,
    instructions: instructions ?? this.instructions,
    items: items ?? this.items,
    status: status ?? this.status,
    createdAt: createdAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'subject': subject,
    'grade': grade,
    'chapter': chapter,
    'schoolName': schoolName,
    'durationMinutes': durationMinutes,
    'instructions': instructions,
    'items': [for (final q in items) q.toJson()],
    // The server calls a finished paper "final".
    'status': status == PaperStatus.ready ? 'final' : 'draft',
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory QuestionPaper.fromJson(Map<String, Object?> j) => QuestionPaper(
    id: j['id']?.toString() ?? '',
    title: j['title']?.toString() ?? 'Question paper',
    subject: j['subject']?.toString() ?? '',
    grade: j['grade']?.toString() ?? '',
    chapter: j['chapter']?.toString() ?? '',
    schoolName: j['schoolName']?.toString() ?? '',
    durationMinutes: (j['durationMinutes'] as num?)?.toInt() ?? 60,
    instructions: j['instructions']?.toString() ?? '',
    items: [
      for (final e in (j['items'] as List?) ?? const [])
        if (e is Map) QuestionItem.fromJson(e.cast<String, Object?>()),
    ],
    status: j['status'] == 'final' ? PaperStatus.ready : PaperStatus.draft,
    createdAt:
        DateTime.tryParse(j['createdAt']?.toString() ?? '')?.toLocal() ??
        DateTime.now(),
  );
}
