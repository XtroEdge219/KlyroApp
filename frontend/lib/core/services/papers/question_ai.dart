/// AI work on MCQ / short / long questions: writing every question a student's
/// pages support, solving them, marking written answers, and the teacher's
/// topic generator and "improve this question".
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../quiz/ai_client.dart';
import '../quiz/quiz_errors.dart';
import 'duplicates.dart';
import 'question_models.dart';

int _idCounter = 0;

/// Unique id for a question written here.
String newQuestionId() =>
    'q${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}';

QuizException _mapAi(AiException e) => QuizException(
  switch (e.kind) {
    AiErrorKind.notConfigured => QuizErrorKind.aiNotConfigured,
    AiErrorKind.blocked => QuizErrorKind.aiBlocked,
    _ => QuizErrorKind.aiFailed,
  },
  e.message,
  retryable: e.retryable,
);

/// Asks once, and once more when the failure might be a blip.
Future<String> _ask(
  AiClient client,
  String system,
  String prompt, {
  required int maxTokens,
  double temperature = 0.4,
  QuizCancelToken? cancel,
}) async {
  for (var attempt = 0; ; attempt++) {
    cancel?.throwIfCancelled();
    try {
      return await client.chat(
        [AiMessage.system(system), AiMessage.user(prompt)],
        json: true,
        temperature: temperature,
        maxTokens: maxTokens,
      );
    } on AiException catch (e) {
      if (attempt == 0 && e.retryable && e.kind != AiErrorKind.rateLimit) {
        continue;
      }
      throw _mapAi(e);
    }
  }
}

/// Runs [tasks] with at most [concurrency] at a time, keeping their order.
Future<List<T>> runPooled<T>(
  List<Future<T> Function()> tasks, {
  int concurrency = 2,
}) async {
  final results = List<T?>.filled(tasks.length, null);
  var next = 0;
  Future<void> worker() async {
    while (next < tasks.length) {
      final i = next++;
      results[i] = await tasks[i]();
    }
  }

  await Future.wait([
    for (var w = 0; w < math.max(1, math.min(concurrency, tasks.length)); w++)
      worker(),
  ]);
  return results.cast<T>();
}

/// Tolerant reading of the JSON models write: code fences, prose around the
/// JSON and the usual key-name variations.
class QuestionJson {
  QuestionJson._();

  static Map<String, Object?> decode(String raw) {
    var s = raw.trim();
    s = s
        .replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '')
        .replaceAll(RegExp(r'\s*```$'), '');
    Object? decoded;
    try {
      decoded = jsonDecode(s);
    } catch (_) {
      final a = s.indexOf('{');
      final b = s.lastIndexOf('}');
      if (a == -1 || b <= a) throw const FormatException('no JSON found');
      decoded = jsonDecode(s.substring(a, b + 1));
    }
    if (decoded is List) return {'items': decoded};
    if (decoded is! Map) throw const FormatException('not an object');
    return decoded.cast<String, Object?>();
  }

  static List<Map<String, Object?>> list(Map<String, Object?> j, List<String> keys) {
    for (final k in keys) {
      final v = j[k];
      if (v is List) {
        return [
          for (final e in v)
            if (e is Map) e.cast<String, Object?>(),
        ];
      }
    }
    return const [];
  }

  static String str(Map<String, Object?> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
      if (v is List && v.isNotEmpty) {
        return v.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).join('\n');
      }
    }
    return '';
  }

  static String _stripOptionPrefix(String o) =>
      o.trim().replaceFirst(RegExp(r'^\(?[A-Da-d][\).:]\s+'), '').trim();

  static String _norm(String s) => DuplicateDetector.normalize(s);

  /// An MCQ with exactly 4 distinct options and one valid answer, options
  /// shuffled so the answer is not always in the same slot. Null if unusable.
  static QuestionItem? mcq(
    Map<String, Object?> m, {
    required math.Random random,
    int difficulty = 2,
    String subject = '',
    String chapter = '',
    int chunk = -1,
  }) {
    final text = str(m, const ['question', 'text', 'stem']);
    if (text.length < 8) return null;
    final rawOpts = m['options'] ?? m['choices'];
    if (rawOpts is! List) return null;
    final options = [for (final o in rawOpts) _stripOptionPrefix('$o')];
    if (options.length != 4 || options.any((o) => o.isEmpty)) return null;
    if (options.map(_norm).toSet().length != 4) return null;

    int? correct;
    final c =
        m['correctIndex'] ??
        m['correct_index'] ??
        m['correct'] ??
        m['answerIndex'] ??
        m['answer'];
    if (c is num && c == c.roundToDouble()) {
      correct = c.toInt();
    } else if (c is String) {
      final t = c.trim();
      final asInt = int.tryParse(t);
      if (asInt != null) {
        correct = asInt;
      } else if (RegExp(r'^\(?[A-Da-d]\)?$').hasMatch(t)) {
        correct = t.replaceAll(RegExp(r'[()]'), '').toUpperCase().codeUnitAt(0) - 65;
      } else {
        final i = options.indexWhere((o) => _norm(o) == _norm(_stripOptionPrefix(t)));
        if (i != -1) correct = i;
      }
    }
    if (correct == null || correct < 0 || correct > 3) return null;

    final order = [0, 1, 2, 3]..shuffle(random);
    final shuffled = [for (final i in order) options[i]];
    return QuestionItem(
      id: newQuestionId(),
      type: QuestionType.mcq,
      text: text,
      options: shuffled,
      correct: order.indexOf(correct),
      explanation: str(m, const ['explanation', 'rationale']),
      subject: subject,
      chapter: chapter,
      topic: str(m, const ['topic', 'category']),
      difficulty: parseDifficulty(m['difficulty'], fallback: difficulty),
      marks: QuestionType.mcq.defaultMarks,
      fromAi: true,
      chunk: chunk,
    );
  }

  /// A short or long question (with its model answer when the model wrote one).
  static QuestionItem? written(
    Map<String, Object?> m,
    QuestionType type, {
    int difficulty = 2,
    String subject = '',
    String chapter = '',
    int chunk = -1,
  }) {
    final text = str(m, const ['question', 'text', 'prompt']);
    if (text.length < 8) return null;
    final marks = (m['marks'] as num?)?.round();
    return QuestionItem(
      id: newQuestionId(),
      type: type,
      text: text,
      answer: str(m, const ['answer', 'modelAnswer', 'model_answer', 'solution']),
      explanation: str(m, const ['markingNotes', 'marking', 'explanation']),
      subject: subject,
      chapter: chapter,
      topic: str(m, const ['topic', 'category']),
      difficulty: parseDifficulty(m['difficulty'], fallback: difficulty),
      marks: marks != null && marks > 0 && marks <= 100 ? marks : type.defaultMarks,
      fromAi: true,
      chunk: chunk,
    );
  }

  /// MCQs, short and long questions from one reply, in that order.
  static List<QuestionItem> items(
    Map<String, Object?> j, {
    required Set<QuestionType> types,
    required math.Random random,
    int difficulty = 2,
    String subject = '',
    String chapter = '',
    int chunk = -1,
  }) => [
    if (types.contains(QuestionType.mcq))
      for (final m in list(j, const ['mcqs', 'mcq', 'multipleChoice', 'questions']))
        ?mcq(m, random: random, difficulty: difficulty, subject: subject, chapter: chapter, chunk: chunk),
    if (types.contains(QuestionType.short))
      for (final m in list(j, const ['short', 'shortQuestions', 'short_questions']))
        ?written(m, QuestionType.short, difficulty: difficulty, subject: subject, chapter: chapter, chunk: chunk),
    if (types.contains(QuestionType.long))
      for (final m in list(j, const ['long', 'longQuestions', 'long_questions']))
        ?written(m, QuestionType.long, difficulty: difficulty, subject: subject, chapter: chapter, chunk: chunk),
  ];
}

/// Splits material into parts the model reads one at a time, on paragraph
/// (else sentence, else word) boundaries. Deterministic: the same text always
/// gives the same parts, so a question's [QuestionItem.chunk] can be looked up
/// again later.
class QuestionChunker {
  QuestionChunker._();

  static const size = 5000;

  /// Between the parts in a stored [GeneratedSet.sourceText] (a form feed),
  /// so the stored text splits back into exactly the parts the questions came
  /// from.
  static const partBreak = '\n\u000c\n';

  /// [parts] joined for storage, whole parts only, at most [maxChars].
  static String join(List<String> parts, {int maxChars = 1 << 30}) {
    final b = StringBuffer();
    for (final p in parts) {
      final add = b.isEmpty ? p.length : partBreak.length + p.length;
      if (b.length + add > maxChars) break;
      if (b.isNotEmpty) b.write(partBreak);
      b.write(p);
    }
    return b.toString();
  }

  /// Stored text cut to [maxChars] on a part boundary.
  static String fit(String stored, int maxChars) =>
      stored.length <= maxChars ? stored : join(split(stored), maxChars: maxChars);

  static List<String> split(String text, {int chunkChars = size}) {
    final t = text.trim();
    if (t.isEmpty) return const [];
    if (t.contains('\u000c')) {
      return [
        for (final p in t.split('\u000c'))
          if (p.trim().isNotEmpty) p.trim(),
      ];
    }
    if (t.length <= chunkChars) return [t];
    final out = <String>[];
    var start = 0;
    while (start < t.length) {
      var end = math.min(t.length, start + chunkChars);
      if (end < t.length) {
        final min = start + chunkChars ~/ 2;
        var cut = t.lastIndexOf('\n\n', end);
        if (cut < min) cut = t.lastIndexOf(RegExp(r'[.!?。]\s'), end);
        if (cut < min) cut = t.lastIndexOf(RegExp(r'\s'), end);
        if (cut >= min) end = cut + 1;
      }
      final part = t.substring(start, end).trim();
      // A tiny tail joins the part before it.
      if (out.isNotEmpty && part.length < chunkChars ~/ 5) {
        out[out.length - 1] = '${out.last}\n\n$part';
      } else if (part.isNotEmpty) {
        out.add(part);
      }
      start = end;
    }
    return out;
  }
}

/// How many questions of each type a part of [chars] characters can support,
/// and the answer length that needs. Output tokens stay under ~3600 so the
/// server's answer cap never cuts the JSON off.
class SetBudget {
  SetBudget._();

  static const maxTokensPerCall = 3600;

  static ({int mcq, int short, int long}) bounds(int chars, Set<QuestionType> types) {
    final k = math.max(1.0, chars / 1000);
    return (
      mcq: types.contains(QuestionType.mcq) ? (k * 3).round().clamp(4, 15) : 0,
      short: types.contains(QuestionType.short) ? (k * 2).round().clamp(3, 10) : 0,
      long: types.contains(QuestionType.long) ? (k * 0.8).round().clamp(1, 4) : 0,
    );
  }

  static int tokens(({int mcq, int short, int long}) b) =>
      math.min(maxTokensPerCall, 250 + b.mcq * 160 + b.short * 55 + b.long * 70);
}

/// One student request: their pages' text and which kinds of question.
class QuestionSetRequest {
  final String text;
  final Set<QuestionType> types;

  /// Plan's material budget; the whole document is read up to this.
  final int maxChars;

  /// Parts written at the same time (more on plans with priority AI).
  final int concurrency;
  final String sourceLabel;

  const QuestionSetRequest({
    required this.text,
    required this.types,
    required this.sourceLabel,
    this.maxChars = 84000,
    this.concurrency = 2,
  });
}

class GeneratedSet {
  final String title;
  final String subject;
  final List<QuestionItem> items;

  /// The text the questions came from, its [QuestionChunker] parts joined
  /// with [QuestionChunker.partBreak] so splitting it gives the same parts.
  final String sourceText;
  final String? notice;

  const GeneratedSet({
    required this.title,
    required this.subject,
    required this.items,
    required this.sourceText,
    this.notice,
  });
}

/// Writes every MCQ, short and long question a student's material supports.
/// Long documents are read part by part, so a 40-page PDF yields a hundred or
/// more questions instead of a fixed handful.
class QuestionSetGenerator {
  final AiClient client;
  final math.Random _random;
  QuestionSetGenerator(this.client, {math.Random? random})
    : _random = random ?? math.Random();

  static const _system =
      'You are an experienced teacher and exam writer. You write exam questions '
      'strictly from the study material the user provides. Reply with one JSON '
      'object and nothing else.';

  static String prompt(String part, ({int mcq, int short, int long}) b, {
    required int index,
    required int total,
  }) {
    final wanted = [
      if (b.mcq > 0) '"mcqs": up to ${b.mcq} multiple-choice questions',
      if (b.short > 0) '"short": up to ${b.short} short-answer questions (answerable in 1-3 sentences)',
      if (b.long > 0) '"long": up to ${b.long} long-answer questions (need a structured answer of a paragraph or more)',
    ];
    final shape = [
      if (b.mcq > 0)
        '"mcqs":[{"question":"...","options":["...","...","...","..."],"correctIndex":0,"explanation":"...","topic":"...","difficulty":"easy|medium|hard"}]',
      if (b.short > 0) '"short":[{"question":"...","topic":"...","difficulty":"easy|medium|hard"}]',
      if (b.long > 0) '"long":[{"question":"...","topic":"...","difficulty":"easy|medium|hard"}]',
    ];
    return '''
${total > 1 ? 'This is part ${index + 1} of $total of a longer document. ' : ''}Write every exam question this material genuinely supports:
${wanted.map((w) => '- $w').join('\n')}

Rules:
- Every question must be answerable from this material alone. No outside facts.
- Cover every fact, definition, process, formula, example and idea in the material; skip nothing important. Write fewer questions only when the material is short.
- Concise, clear, self-contained questions; never say "according to the text" or "the passage".
- No two questions may ask the same thing, within or across types.
- MCQs: exactly 4 options, one correct, plausible distractors of similar length, no "All/None of the above", correct answer in varied positions; "explanation" is 1 sentence.
- Mix difficulties: easy recall, medium understanding, hard application.
- "topic": a 1-4 word label.
- Write in the same language as the material.
- Questions only for short and long, no answers.

Return JSON in exactly this shape:
{"title":"short title for the whole set","subject":"school subject",${shape.join(',')}}

Material:
"""
$part
"""''';
  }

  Future<GeneratedSet> generate(
    QuestionSetRequest r, {
    QuizCancelToken? cancel,
    void Function(int done, int total, int questions)? onProgress,
  }) async {
    if (r.types.isEmpty) {
      throw const QuizException(
        QuizErrorKind.generationFailed,
        'Pick at least one kind of question.',
      );
    }
    // Form feeds mark stored part breaks; the material must not carry its own.
    final text = r.text.replaceAll('\u000c', '\n');
    final material = text.length > r.maxChars
        ? text.substring(0, r.maxChars)
        : text;
    final parts = QuestionChunker.split(material);
    if (parts.isEmpty) {
      throw const QuizException(
        QuizErrorKind.noText,
        'No readable text was found in your pages.',
      );
    }

    String? title;
    String? subject;
    var done = 0;
    var count = 0;
    QuizException? lastError;
    onProgress?.call(0, parts.length, 0);

    final results = await runPooled<List<QuestionItem>?>([
      for (var i = 0; i < parts.length; i++)
        () async {
          final b = SetBudget.bounds(parts[i].length, r.types);
          try {
            final raw = await _ask(
              client,
              _system,
              prompt(parts[i], b, index: i, total: parts.length),
              maxTokens: SetBudget.tokens(b),
              temperature: 0.5,
              cancel: cancel,
            );
            final j = QuestionJson.decode(raw);
            title ??= _clean(j['title']);
            subject ??= _clean(j['subject']);
            final items = QuestionJson.items(
              j,
              types: r.types,
              random: _random,
              chunk: i,
            );
            count += items.length;
            return items;
          } on FormatException {
            return null;
          } on QuizException catch (e) {
            if (e.kind == QuizErrorKind.cancelled ||
                e.kind == QuizErrorKind.aiBlocked ||
                e.kind == QuizErrorKind.aiNotConfigured) {
              rethrow;
            }
            lastError = e;
            return null;
          } finally {
            done++;
            if (!(cancel?.isCancelled ?? false)) {
              onProgress?.call(done, parts.length, count);
            }
          }
        },
    ], concurrency: r.concurrency);
    cancel?.throwIfCancelled();

    final subj = subject ?? '';
    final all = DuplicateDetector.dedupe([
      for (final list in results)
        if (list != null)
          for (final q in list) subj.isEmpty ? q : q.copyWith(subject: subj),
    ]);
    // Group by type, keeping document order within each type.
    final items = [
      for (final t in QuestionType.values) ...ofType(all, t),
    ];
    if (items.isEmpty) {
      throw lastError ??
          const QuizException(
            QuizErrorKind.generationFailed,
            'The AI could not write usable questions from this material. '
            'Try again, or add pages with more text.',
            retryable: true,
          );
    }
    final failed = results.where((r) => r == null).length;
    final missingTypes = [
      for (final t in r.types)
        if (!items.any((q) => q.type == t)) t.sectionTitle.toLowerCase(),
    ];
    final notices = [
      if (failed > 0)
        '$failed of ${parts.length} parts of the material could not be read by the AI, so some questions may be missing.',
      if (material.length < r.text.length)
        'Your plan reads the first ${(r.maxChars / 1000).round()}k characters of the material.',
      if (missingTypes.isNotEmpty)
        'The material did not support any ${missingTypes.join(' or ')}.',
    ];
    return GeneratedSet(
      title: title ?? r.sourceLabel,
      subject: subj,
      items: items,
      sourceText: QuestionChunker.join(parts),
      notice: notices.isEmpty ? null : notices.join(' '),
    );
  }

  static String? _clean(Object? v) {
    final s = v?.toString().trim() ?? '';
    return s.isEmpty ? null : s;
  }
}

/// Writes model answers for short and long questions (MCQs already carry
/// theirs). With [sourceText] the answers come from the student's material;
/// without it (teacher papers) from the subject and level.
class QuestionSolver {
  final AiClient client;
  QuestionSolver(this.client);

  static const _system =
      'You are an expert teacher writing a model answer key. Reply with one JSON '
      'object and nothing else.';

  static int _cost(QuestionItem q) => q.type == QuestionType.long ? 420 : 140;

  static String prompt(
    List<QuestionItem> batch, {
    String context = '',
    String subject = '',
    String level = '',
  }) {
    final qs = [
      for (final q in batch)
        {
          'id': q.id,
          'type': q.type.name,
          'marks': q.effectiveMarks,
          'question': q.text,
        },
    ];
    return '''
Write the model answer for each question below${subject.isEmpty ? '' : ' ($subject${level.isEmpty ? '' : ', $level'})'}.

Rules:
- ${context.isEmpty ? 'Answer accurately at the level of the course.' : 'Base every answer on the material below; add only well-known facts needed to complete it.'}
- Short questions: 1-3 clear sentences.
- Long questions: a well-structured answer (key points, steps or a short paragraph each), sized to the marks.
- Show working for calculations. Write in the same language as the question.
- "markingNotes": the key points a marker should look for, in one line.

Return JSON: {"answers":[{"id":"...","answer":"...","markingNotes":"..."}]}

Questions:
${jsonEncode(qs)}
${context.isEmpty ? '' : '\nMaterial:\n"""\n$context\n"""'}''';
  }

  /// [items] with every unanswered short/long question answered (questions
  /// the AI skipped stay unanswered). [onProgress] reports answered counts.
  Future<List<QuestionItem>> solve(
    List<QuestionItem> items, {
    String sourceText = '',
    String subject = '',
    String level = '',
    int concurrency = 2,
    QuizCancelToken? cancel,
    void Function(int done, int total)? onProgress,
  }) async {
    final todo = [
      for (final q in items)
        if (!q.isMcq && q.answer.trim().isEmpty) q,
    ];
    if (todo.isEmpty) return items;
    final parts = QuestionChunker.split(sourceText);

    // Batches share one part of the material and stay under the token cap.
    final byChunk = <int, List<QuestionItem>>{};
    for (final q in todo) {
      final c = parts.isEmpty
          ? -1
          : (q.chunk >= 0 && q.chunk < parts.length ? q.chunk : _bestPart(q, parts));
      (byChunk[c] ??= []).add(q);
    }
    final batches = <(int, List<QuestionItem>)>[];
    for (final e in byChunk.entries) {
      var cur = <QuestionItem>[];
      var cost = 0;
      for (final q in e.value) {
        if (cur.isNotEmpty && (cost + _cost(q) > 3200 || cur.length >= 12)) {
          batches.add((e.key, cur));
          cur = [];
          cost = 0;
        }
        cur.add(q);
        cost += _cost(q);
      }
      if (cur.isNotEmpty) batches.add((e.key, cur));
    }

    final answers = <String, ({String answer, String notes})>{};
    var done = 0;
    QuizException? lastError;
    onProgress?.call(0, todo.length);
    await runPooled<void>([
      for (final (chunk, batch) in batches)
        () async {
          try {
            final raw = await _ask(
              client,
              _system,
              prompt(
                batch,
                context: chunk >= 0 ? parts[chunk] : '',
                subject: subject,
                level: level,
              ),
              maxTokens: math.min(
                SetBudget.maxTokensPerCall,
                200 + batch.fold(0, (s, q) => s + _cost(q)),
              ),
              temperature: 0.3,
              cancel: cancel,
            );
            final j = QuestionJson.decode(raw);
            final list = QuestionJson.list(j, const ['answers', 'items']);
            for (var i = 0; i < list.length; i++) {
              final m = list[i];
              final id = m['id']?.toString();
              final target = batch.any((q) => q.id == id)
                  ? id!
                  : (i < batch.length ? batch[i].id : null);
              final a = QuestionJson.str(m, const ['answer', 'modelAnswer']);
              if (target != null && a.isNotEmpty) {
                answers[target] = (
                  answer: a,
                  notes: QuestionJson.str(m, const ['markingNotes', 'notes']),
                );
              }
            }
          } on FormatException {
            // Skipped questions stay unanswered and can be solved again.
          } on QuizException catch (e) {
            if (e.kind == QuizErrorKind.cancelled ||
                e.kind == QuizErrorKind.aiBlocked ||
                e.kind == QuizErrorKind.aiNotConfigured) {
              rethrow;
            }
            lastError = e;
          } finally {
            done += batch.length;
            if (!(cancel?.isCancelled ?? false)) onProgress?.call(done, todo.length);
          }
        },
    ], concurrency: concurrency);
    cancel?.throwIfCancelled();
    if (answers.isEmpty) {
      throw lastError ??
          const QuizException(
            QuizErrorKind.generationFailed,
            'The AI could not answer these questions. Try again.',
            retryable: true,
          );
    }
    return [
      for (final q in items)
        if (answers[q.id] case final a?)
          q.copyWith(
            answer: a.answer,
            explanation: q.explanation.isEmpty ? a.notes : q.explanation,
          )
        else
          q,
    ];
  }

  /// The part sharing the most words with [q].
  static int _bestPart(QuestionItem q, List<String> parts) {
    final words = DuplicateDetector.normalize(q.text)
        .split(' ')
        .where((w) => w.length > 3)
        .toSet();
    var best = 0;
    var bestScore = -1;
    for (var i = 0; i < parts.length; i++) {
      final p = DuplicateDetector.normalize(parts[i]);
      final score = words.where(p.contains).length;
      if (score > bestScore) {
        best = i;
        bestScore = score;
      }
    }
    return best;
  }
}

/// Suggests marks (whole or half) and one line of feedback for written
/// answers, against the model answer. Blank answers get 0 without asking.
class AnswerEvaluator {
  final AiClient client;
  AnswerEvaluator(this.client);

  static const _system =
      'You are a fair, consistent examiner. You mark student answers against '
      'the model answer and give brief, specific feedback. Reply with one JSON '
      'object and nothing else.';

  static String prompt(List<(QuestionItem, String)> batch) {
    final rows = [
      for (final (q, a) in batch)
        {
          'id': q.id,
          'question': q.text,
          'maxMarks': q.effectiveMarks,
          'modelAnswer': q.answer,
          if (q.explanation.isNotEmpty) 'markingNotes': q.explanation,
          'studentAnswer': a,
        },
    ];
    return '''
Mark each student answer out of its maxMarks.

Rules:
- Award marks for correct points and understanding, even in different words, spelling slips or another order.
- No marks for wrong, irrelevant or copied-question answers. Marks may be whole or half (e.g. 2.5).
- "feedback": one short sentence: what was good and what was missing or wrong. Address the student as "you".
- If there is no model answer, mark from your own knowledge of the subject.

Return JSON: {"marks":[{"id":"...","marks":0,"feedback":"..."}]}

Answers:
${jsonEncode(rows)}''';
  }

  Future<Map<String, AnswerMark>> evaluate(
    List<(QuestionItem, String)> answers, {
    int concurrency = 2,
    QuizCancelToken? cancel,
    void Function(int done, int total)? onProgress,
  }) async {
    final out = <String, AnswerMark>{};
    final todo = <(QuestionItem, String)>[];
    for (final (q, a) in answers) {
      if (a.trim().isEmpty) {
        out[q.id] = AnswerMark(
          marks: 0,
          max: q.effectiveMarks,
          feedback: 'Not answered.',
        );
      } else {
        todo.add((q, a));
      }
    }
    if (todo.isEmpty) return out;
    final batches = <List<(QuestionItem, String)>>[
      for (var i = 0; i < todo.length; i += 10)
        todo.sublist(i, math.min(todo.length, i + 10)),
    ];
    var done = 0;
    QuizException? lastError;
    onProgress?.call(0, todo.length);
    await runPooled<void>([
      for (final batch in batches)
        () async {
          try {
            final raw = await _ask(
              client,
              _system,
              prompt(batch),
              maxTokens: 200 + batch.length * 90,
              temperature: 0.2,
              cancel: cancel,
            );
            final list = QuestionJson.list(
              QuestionJson.decode(raw),
              const ['marks', 'results', 'items'],
            );
            for (var i = 0; i < list.length; i++) {
              final m = list[i];
              final id = m['id']?.toString();
              final q = batch
                  .map((b) => b.$1)
                  .firstWhere(
                    (q) => q.id == id,
                    orElse: () => i < batch.length ? batch[i].$1 : batch.first.$1,
                  );
              final score = m['marks'] ?? m['score'];
              final v = score is num ? score.toDouble() : double.tryParse('$score');
              if (v == null) continue;
              out[q.id] = AnswerMark(
                marks: roundHalf(v.clamp(0, q.effectiveMarks).toDouble()),
                max: q.effectiveMarks,
                feedback: QuestionJson.str(m, const ['feedback', 'comment']),
              );
            }
          } on FormatException {
            // Unmarked answers can be marked again or by hand.
          } on QuizException catch (e) {
            if (e.kind == QuizErrorKind.cancelled ||
                e.kind == QuizErrorKind.aiBlocked ||
                e.kind == QuizErrorKind.aiNotConfigured) {
              rethrow;
            }
            lastError = e;
          } finally {
            done += batch.length;
            if (!(cancel?.isCancelled ?? false)) onProgress?.call(done, todo.length);
          }
        },
    ], concurrency: concurrency);
    cancel?.throwIfCancelled();
    if (todo.every((t) => !out.containsKey(t.$1.id))) {
      throw lastError ??
          const QuizException(
            QuizErrorKind.generationFailed,
            'The AI could not mark these answers. Try again.',
            retryable: true,
          );
    }
    return out;
  }

  static double roundHalf(double v) => (v * 2).round() / 2;
}

/// A teacher's request: what the questions are about and how many of each.
class TopicRequest {
  final String subject;
  final String chapter;
  final String topics;

  /// Class / grade / level, e.g. "Grade 9" or "A level".
  final String level;
  final int difficulty;
  final int mcqs;
  final int shorts;
  final int longs;

  /// Optional notes or a chapter's text to write from.
  final String material;

  const TopicRequest({
    required this.subject,
    this.chapter = '',
    this.topics = '',
    this.level = '',
    this.difficulty = 2,
    this.mcqs = 0,
    this.shorts = 0,
    this.longs = 0,
    this.material = '',
  });

  int get total => mcqs + shorts + longs;
}

/// Writes MCQs, short and long questions with answers for a subject, chapter
/// and topic (the teacher's AI generator). Big requests go in several calls.
class TopicQuestionGenerator {
  final AiClient client;
  final math.Random _random;
  TopicQuestionGenerator(this.client, {math.Random? random})
    : _random = random ?? math.Random();

  static const _system =
      'You are an experienced teacher and examiner who writes accurate, '
      'curriculum-appropriate exam questions with model answers. Reply with '
      'one JSON object and nothing else.';

  static String difficultyRule(int d) => switch (d) {
    1 => 'EASY: recall of facts, definitions and simple one-step use.',
    3 => 'HARD: multi-step reasoning, analysis, application to new situations.',
    _ => 'MEDIUM: understanding, explaining, comparing and standard application.',
  };

  static String prompt(
    TopicRequest r, {
    required int mcqs,
    required int shorts,
    required int longs,
    List<String> avoid = const [],
  }) {
    final about = [
      'Subject: ${r.subject}',
      if (r.level.isNotEmpty) 'Level: ${r.level}',
      if (r.chapter.isNotEmpty) 'Chapter: ${r.chapter}',
      if (r.topics.isNotEmpty) 'Topics: ${r.topics}',
    ].join('\n');
    final shape = [
      if (mcqs > 0)
        '"mcqs":[{"question":"...","options":["...","...","...","..."],"correctIndex":0,"explanation":"...","topic":"..."}]',
      if (shorts > 0) '"short":[{"question":"...","answer":"...","topic":"..."}]',
      if (longs > 0) '"long":[{"question":"...","answer":"...","markingNotes":"...","topic":"..."}]',
    ];
    return '''
Write exam questions.
$about
Difficulty — ${difficultyRule(r.difficulty)}

Write exactly: ${[if (mcqs > 0) '$mcqs MCQs', if (shorts > 0) '$shorts short questions', if (longs > 0) '$longs long questions'].join(', ')}.

Rules:
- Accurate and suitable for the level. Clear, concise, self-contained.
- Spread questions across the chapter/topics; no two ask the same thing.
- MCQs: 4 options, one correct, plausible distractors, no "All/None of the above"; "explanation" 1 sentence.
- Short: answerable in 1-3 sentences; "answer" is the model answer.
- Long: need a structured answer; "answer" lists the key points; "markingNotes" says how marks are earned.
- "topic": a 1-4 word label.
${r.material.trim().isEmpty ? '' : '- Base the questions on the teacher\'s material below.\n'}${avoid.isEmpty ? '' : '- Do NOT repeat these existing questions:\n${avoid.map((q) => '  * $q').join('\n')}\n'}
Return JSON: {${shape.join(',')}}
${r.material.trim().isEmpty ? '' : '\nMaterial:\n"""\n${r.material.length > 12000 ? r.material.substring(0, 12000) : r.material}\n"""'}''';
  }

  static int _tokens(int m, int s, int l) => 250 + m * 170 + s * 150 + l * 480;

  /// Questions for [r], tagged with its subject, chapter and difficulty.
  /// [existing] questions are not repeated.
  Future<List<QuestionItem>> generate(
    TopicRequest r, {
    Iterable<QuestionItem> existing = const [],
    QuizCancelToken? cancel,
    void Function(int done, int total)? onProgress,
  }) async {
    if (r.total <= 0) return const [];
    final out = <QuestionItem>[];
    var empty = 0;
    onProgress?.call(0, r.total);
    while (empty < 2) {
      cancel?.throwIfCancelled();
      var m = r.mcqs - ofType(out, QuestionType.mcq).length;
      var s = r.shorts - ofType(out, QuestionType.short).length;
      var l = r.longs - ofType(out, QuestionType.long).length;
      if (m <= 0 && s <= 0 && l <= 0) break;
      m = math.max(0, m);
      s = math.max(0, s);
      l = math.max(0, l);
      // Fit one call: longs first (fewest), then shorts, then MCQs.
      l = math.min(l, 4);
      while (s > 0 && _tokens(0, s, l) > SetBudget.maxTokensPerCall) {
        s--;
      }
      while (m > 0 && _tokens(m, s, l) > SetBudget.maxTokensPerCall) {
        m--;
      }
      final avoid = [
        for (final q in [...existing, ...out].reversed.take(40)) q.text,
      ];
      final raw = await _ask(
        client,
        _system,
        prompt(r, mcqs: m, shorts: s, longs: l, avoid: avoid),
        maxTokens: _tokens(m, s, l),
        temperature: 0.6,
        cancel: cancel,
      );
      List<QuestionItem> got;
      try {
        got = QuestionJson.items(
          QuestionJson.decode(raw),
          types: {
            if (m > 0) QuestionType.mcq,
            if (s > 0) QuestionType.short,
            if (l > 0) QuestionType.long,
          },
          random: _random,
          difficulty: r.difficulty,
          subject: r.subject,
          chapter: r.chapter,
        );
      } on FormatException {
        got = const [];
      }
      // Only as many of each type as asked for, never a repeat.
      got = [
        ...ofType(got, QuestionType.mcq).take(m),
        ...ofType(got, QuestionType.short).take(s),
        ...ofType(got, QuestionType.long).take(l),
      ];
      final fresh = DuplicateDetector.dedupe(got, existing: [...existing, ...out]);
      if (fresh.isEmpty) {
        empty++;
      } else {
        empty = 0;
        out.addAll(fresh);
      }
      onProgress?.call(math.min(out.length, r.total), r.total);
    }
    cancel?.throwIfCancelled();
    if (out.isEmpty) {
      throw const QuizException(
        QuizErrorKind.generationFailed,
        'The AI could not write usable questions. Try again or change the topic.',
        retryable: true,
      );
    }
    return [for (final t in QuestionType.values) ...ofType(out, t)];
  }
}

/// Rewrites one question to be clearer and better targeted, keeping its type,
/// marks and meaning (the teacher reviews the suggestion before using it).
class QuestionImprover {
  final AiClient client;
  final math.Random _random;
  QuestionImprover(this.client, {math.Random? random})
    : _random = random ?? math.Random();

  static const _system =
      'You are an expert exam editor. Reply with one JSON object and nothing else.';

  static String prompt(QuestionItem q, {String instruction = '', String level = ''}) {
    final key = switch (q.type) {
      QuestionType.mcq => 'mcqs',
      QuestionType.short => 'short',
      QuestionType.long => 'long',
    };
    final shape = q.isMcq
        ? '{"mcqs":[{"question":"...","options":["...","...","...","..."],"correctIndex":0,"explanation":"...","topic":"..."}]}'
        : '{"$key":[{"question":"...","answer":"...","markingNotes":"...","topic":"..."}]}';
    return '''
Improve this ${q.type.label.toLowerCase()}${q.subject.isEmpty ? '' : ' (${q.subject}${level.isEmpty ? '' : ', $level'})'}: make it clear, concise, unambiguous and correct, at ${difficultyName(q.difficulty).toLowerCase()} difficulty, worth ${q.effectiveMarks} mark${q.effectiveMarks == 1 ? '' : 's'}. Keep what it tests.
${instruction.trim().isEmpty ? '' : 'Teacher\'s request: ${instruction.trim()}\n'}${q.isMcq ? 'Exactly 4 options, one correct, plausible distractors, no "All/None of the above".' : 'Include a model answer sized to the marks.'}

Current question:
${jsonEncode(q.toJson()..remove('id'))}

Return JSON: $shape''';
  }

  Future<QuestionItem> improve(
    QuestionItem q, {
    String instruction = '',
    String level = '',
  }) async {
    final raw = await _ask(
      client,
      _system,
      prompt(q, instruction: instruction, level: level),
      maxTokens: q.type == QuestionType.long ? 900 : 500,
      temperature: 0.5,
    );
    List<QuestionItem> got;
    try {
      got = QuestionJson.items(
        QuestionJson.decode(raw),
        types: {q.type},
        random: _random,
        difficulty: q.difficulty,
        subject: q.subject,
        chapter: q.chapter,
      );
    } on FormatException {
      got = const [];
    }
    if (got.isEmpty) {
      throw const QuizException(
        QuizErrorKind.generationFailed,
        'The AI did not return a usable question. Try again.',
        retryable: true,
      );
    }
    final b = got.first;
    return q.copyWith(
      text: b.text,
      options: q.isMcq ? b.options : null,
      correct: q.isMcq ? b.correct : null,
      answer: q.isMcq ? null : (b.answer.isEmpty ? q.answer : b.answer),
      explanation: b.explanation.isEmpty ? q.explanation : b.explanation,
      topic: q.topic.isEmpty ? b.topic : q.topic,
      fromAi: true,
    );
  }
}
