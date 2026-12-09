import 'dart:convert';
import 'dart:math' as math;

import '../../../models/models.dart';
import 'ai_client.dart';
import 'quiz_errors.dart';

/// What the user asked for.
class QuizRequest {
  final String text;
  final int count;

  /// 1 = easy, 2 = medium, 3 = hard.
  final int difficulty;

  /// Used for the quiz title and as the fallback topic.
  final String sourceLabel;

  /// How much of [text] the model reads; bigger plans read more.
  final int maxChars;

  const QuizRequest({
    required this.text,
    required this.count,
    required this.difficulty,
    required this.sourceLabel,
    this.maxChars = TextBudget.maxChars,
  });
}

class GeneratedQuiz {
  final String title;
  final List<McqQuestion> questions;

  /// True when an AI model wrote the questions, false for the offline fallback.
  final bool usedAi;

  /// Something worth telling the user (e.g. fewer questions than requested).
  final String? notice;

  const GeneratedQuiz({
    required this.title,
    required this.questions,
    required this.usedAi,
    this.notice,
  });
}

abstract class McqGenerator {
  Future<GeneratedQuiz> generate(QuizRequest request);
}

String difficultyLabel(int difficulty) => switch (difficulty) {
  1 => 'Easy',
  3 => 'Hard',
  _ => 'Medium',
};

/// Keeps the prompt inside a sane size. Long documents are sampled from
/// evenly spaced places so the quiz still covers the whole thing.
class TextBudget {
  TextBudget._();

  static const int maxChars = 28000;

  /// Material worth sending for [questions] questions: 5 need ~16k chars, 13
  /// or more get the full plan budget. Prompt text is input tokens on every
  /// call, so a short quiz does not pay for a long excerpt.
  static int forQuestions(int questions) => 8000 + questions * 1600;

  static String fit(String text, {int maxChars = TextBudget.maxChars}) {
    if (text.length <= maxChars) return text;
    const parts = 6;
    final per = maxChars ~/ parts;
    final stride = (text.length - per) / (parts - 1);
    final out = StringBuffer();
    for (var i = 0; i < parts; i++) {
      var start = (stride * i).round();
      var end = math.min(text.length, start + per);
      // Snap to word boundaries so we don't cut words in half.
      if (start > 0) {
        final sp = text.indexOf(RegExp(r'\s'), start);
        if (sp != -1 && sp < end) start = sp + 1;
      }
      if (end < text.length) {
        final sp = text.lastIndexOf(RegExp(r'\s'), end);
        if (sp > start) end = sp;
      }
      if (i > 0) out.write('\n[…]\n');
      out.write(text.substring(start, end));
    }
    return out.toString();
  }
}

/// Parses and validates the JSON a model returns. Tolerant of code fences,
/// stray prose around the JSON and the usual key-name variations.
class McqParser {
  McqParser._();

  static ({String? title, String? subject, List<Map<String, Object?>> items})
  _decode(String raw) {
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
      final la = s.indexOf('[');
      final lb = s.lastIndexOf(']');
      if (a != -1 && b > a && (la == -1 || a < la)) {
        decoded = jsonDecode(s.substring(a, b + 1));
      } else if (la != -1 && lb > la) {
        decoded = jsonDecode(s.substring(la, lb + 1));
      } else {
        throw const FormatException('no JSON found');
      }
    }
    String? title;
    String? subject;
    List? list;
    if (decoded is Map) {
      title = decoded['title'] as String?;
      subject = decoded['subject'] as String?;
      list =
          (decoded['questions'] ?? decoded['mcqs'] ?? decoded['items'])
              as List?;
    } else if (decoded is List) {
      list = decoded;
    }
    if (list == null) throw const FormatException('no questions array');
    return (
      title: title,
      subject: subject,
      items: [
        for (final e in list)
          if (e is Map) e.cast<String, Object?>(),
      ],
    );
  }

  static String _stripOptionPrefix(String o) =>
      o.trim().replaceFirst(RegExp(r'^\(?[A-Da-d][\).:]\s+'), '').trim();

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  /// Validates one raw item. Returns null when it is unusable.
  static ({
    String text,
    List<String> options,
    int correct,
    String explanation,
    String topic,
  })?
  _validate(Map<String, Object?> m) {
    final text =
        (m['question'] ?? m['text'] ?? m['stem'])?.toString().trim() ?? '';
    if (text.length < 8) return null;

    final rawOpts = m['options'] ?? m['choices'] ?? m['answers'];
    if (rawOpts is! List) return null;
    final options = [for (final o in rawOpts) _stripOptionPrefix(o.toString())];
    if (options.length != 4 || options.any((o) => o.isEmpty)) return null;
    if (options.map(_norm).toSet().length != 4) return null;

    int? correct;
    final c =
        m['correctIndex'] ??
        m['correct_index'] ??
        m['correct'] ??
        m['answerIndex'] ??
        m['answer'];
    if (c is int) {
      correct = c;
    } else if (c is num && c == c.roundToDouble()) {
      correct = c.toInt();
    } else if (c is String) {
      final t = c.trim();
      final asInt = int.tryParse(t);
      if (asInt != null) {
        correct = asInt;
      } else if (RegExp(r'^[A-Da-d]$').hasMatch(t)) {
        correct = t.toUpperCase().codeUnitAt(0) - 65;
      } else {
        final i = options.indexWhere(
          (o) => _norm(o) == _norm(_stripOptionPrefix(t)),
        );
        if (i != -1) correct = i;
      }
    }
    if (correct == null || correct < 0 || correct > 3) return null;

    final explanation =
        (m['explanation'] ?? m['rationale'])?.toString().trim() ?? '';
    final topic = (m['topic'] ?? m['category'])?.toString().trim() ?? '';
    return (
      text: text,
      options: options,
      correct: correct,
      explanation: explanation,
      topic: topic,
    );
  }

  /// Returns valid questions (options shuffled so the correct answer is not
  /// biased towards any slot), plus the model's suggested title and subject.
  static ({String? title, String? subject, List<McqQuestion> questions}) parse(
    String raw, {
    required int difficulty,
    required String fallbackTopic,
    required String Function() newId,
    required math.Random random,
    Set<String> exclude = const {},
  }) {
    final decoded = _decode(raw);
    final seen = {...exclude};
    final out = <McqQuestion>[];
    for (final item in decoded.items) {
      final v = _validate(item);
      if (v == null) continue;
      if (!seen.add(_norm(v.text))) continue;

      final order = [0, 1, 2, 3]..shuffle(random);
      final shuffled = [for (final i in order) v.options[i]];
      final correct = order.indexOf(v.correct);
      out.add(
        McqQuestion(
          id: newId(),
          subject: (decoded.subject?.trim().isNotEmpty ?? false)
              ? decoded.subject!.trim()
              : 'General',
          topic: v.topic.isEmpty ? fallbackTopic : v.topic,
          text: v.text,
          options: shuffled,
          correct: correct,
          explanation: v.explanation.isEmpty
              ? 'The correct answer is “${shuffled[correct]}”.'
              : v.explanation,
          difficulty: difficulty,
        ),
      );
    }
    return (title: decoded.title, subject: decoded.subject, questions: out);
  }
}

/// Writes MCQs with an AI model that understands the uploaded material.
class AiMcqGenerator implements McqGenerator {
  final AiClient client;
  final math.Random _random;
  int _idCounter = 0;

  AiMcqGenerator(this.client, {math.Random? random})
    : _random = random ?? math.Random();

  String _newId() =>
      'ai${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}';

  static const _system =
      'You are an expert exam writer. You write multiple-choice questions strictly '
      'from the study material the user provides. Reply with one JSON object and '
      'nothing else.';

  static String _difficultyRule(int d) => switch (d) {
    1 => 'EASY: direct recall of facts, definitions and terms stated in the material.',
    3 =>
      'HARD: multi-step reasoning, inference, applying ideas to new situations and '
          'subtle distinctions. Distractors must be very plausible.',
    _ => 'MEDIUM: understanding and applying concepts, comparing ideas, explaining why.',
  };

  String _prompt(
    String material,
    int count,
    int difficulty,
    List<String> avoid,
  ) {
    return '''
Create exactly $count multiple-choice questions from the study material below.

Difficulty — ${_difficultyRule(difficulty)}

Rules:
- Use only information in the material. No outside facts.
- Write self-contained questions; never say "according to the text" or refer to the material.
- Exactly 4 options per question and exactly one correct option.
- The 3 wrong options must be plausible, similar in length and style to the right one, and clearly wrong according to the material.
- Do not use "All of the above" or "None of the above".
- Put the correct answer in a varied position.
- Cover different parts of the material. No duplicate questions.
- "explanation": 1-2 sentences saying why the correct answer is right.
- "topic": a 1-4 word topic label.
- Write in the same language as the material.
${avoid.isEmpty ? '' : '- Do NOT repeat these existing questions:\n${avoid.map((q) => '  * $q').join('\n')}\n'}
Return JSON in exactly this shape:
{"title":"short quiz title","subject":"school subject","questions":[{"question":"...","options":["...","...","...","..."],"correctIndex":0,"explanation":"...","topic":"..."}]}

Study material:
"""
$material
"""''';
  }

  Future<List<McqQuestion>> _ask(
    QuizRequest r,
    String material,
    int count,
    List<String> avoid,
    void Function(String? title, String? subject) onMeta,
    Set<String> exclude,
  ) async {
    final String raw;
    try {
      raw = await client.chat(
        [
          const AiMessage.system(_system),
          AiMessage.user(_prompt(material, count, r.difficulty, avoid)),
        ],
        json: true,
        temperature: 0.5,
        maxTokens: AiBudget.quiz(count),
      );
    } on AiException catch (e) {
      throw QuizException(
        switch (e.kind) {
          AiErrorKind.notConfigured => QuizErrorKind.aiNotConfigured,
          AiErrorKind.blocked => QuizErrorKind.aiBlocked,
          _ => QuizErrorKind.aiFailed,
        },
        e.message,
        retryable: e.retryable,
      );
    }
    try {
      final parsed = McqParser.parse(
        raw,
        difficulty: r.difficulty,
        fallbackTopic: r.sourceLabel,
        newId: _newId,
        random: _random,
        exclude: exclude,
      );
      onMeta(parsed.title, parsed.subject);
      return parsed.questions;
    } on FormatException {
      return const [];
    }
  }

  @override
  Future<GeneratedQuiz> generate(QuizRequest request) async {
    final material = TextBudget.fit(
      request.text,
      maxChars: math.min(
        request.maxChars,
        TextBudget.forQuestions(request.count),
      ),
    );
    String? title;
    String? subject;
    void onMeta(String? t, String? s) {
      title ??= (t?.trim().isEmpty ?? true) ? null : t!.trim();
      subject ??= (s?.trim().isEmpty ?? true) ? null : s!.trim();
    }

    final questions = <McqQuestion>[
      ...await _ask(
        request,
        material,
        request.count,
        const [],
        onMeta,
        const {},
      ),
    ];

    // One top-up round if the model returned too few usable questions.
    if (questions.length < request.count) {
      final missing = request.count - questions.length;
      final avoid = [for (final q in questions) q.text];
      final more = await _ask(request, material, missing, avoid, onMeta, {
        for (final q in questions) _normalise(q.text),
      });
      questions.addAll(more);
    }

    if (questions.isEmpty) {
      throw const QuizException(
        QuizErrorKind.generationFailed,
        'The AI could not produce usable questions from this material. '
        'Try again, or use a file with more text.',
        retryable: true,
      );
    }
    final trimmed = questions.take(request.count).toList();
    final resolvedSubject = subject;
    final finalQuestions = resolvedSubject == null
        ? trimmed
        : [
            for (final q in trimmed)
              McqQuestion(
                id: q.id,
                subject: resolvedSubject,
                topic: q.topic,
                text: q.text,
                options: q.options,
                correct: q.correct,
                explanation: q.explanation,
                difficulty: q.difficulty,
              ),
          ];
    return GeneratedQuiz(
      title: title ?? request.sourceLabel,
      questions: finalQuestions,
      usedAi: true,
      notice: finalQuestions.length < request.count
          ? 'The AI produced ${finalQuestions.length} of ${request.count} requested questions.'
          : null,
    );
  }

  static String _normalise(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

/// Fallback used when no AI key is configured: builds fill-in-the-blank
/// questions from sentences in the text. Plain heuristics, no network.
class OfflineMcqGenerator implements McqGenerator {
  final math.Random _random;
  int _idCounter = 0;

  OfflineMcqGenerator({math.Random? random})
    : _random = random ?? math.Random();

  static const _stop = {
    'about',
    'after',
    'again',
    'also',
    'because',
    'been',
    'before',
    'being',
    'between',
    'both',
    'could',
    'during',
    'each',
    'every',
    'from',
    'have',
    'having',
    'here',
    'however',
    'into',
    'more',
    'most',
    'much',
    'must',
    'other',
    'over',
    'same',
    'should',
    'since',
    'some',
    'such',
    'than',
    'that',
    'their',
    'them',
    'then',
    'there',
    'these',
    'they',
    'this',
    'those',
    'through',
    'under',
    'until',
    'upon',
    'used',
    'using',
    'very',
    'were',
    'what',
    'when',
    'where',
    'which',
    'while',
    'will',
    'with',
    'within',
    'without',
    'would',
    'your',
    'often',
    'called',
    'known',
    'usually',
    'whether',
    'another',
    'among',
    'around',
    'become',
    'becomes',
    'many',
    'make',
    'makes',
    'made',
    'only',
    'just',
    'like',
  };

  static List<String> _sentences(String text) {
    final flat = text.replaceAll(RegExp(r'\s*\n\s*'), ' ');
    final parts = flat.split(RegExp(r'(?<=[.!?])\s+(?=[A-Z0-9“"(])'));
    return [
      for (final p in parts)
        if (p.trim().split(RegExp(r'\s+')).length >= 7 &&
            p.trim().length >= 45 &&
            p.trim().length <= 260)
          p.trim(),
    ];
  }

  static Map<String, int> _frequencies(String text) {
    final freq = <String, int>{};
    for (final m in RegExp(r"[A-Za-z][A-Za-z\-']{4,}").allMatches(text)) {
      final w = m[0]!.toLowerCase();
      if (_stop.contains(w)) continue;
      freq[w] = (freq[w] ?? 0) + 1;
    }
    return freq;
  }

  static final _termRe = RegExp(
    r"\b\d+(?:[.,]\d+)?%?|\b[A-Za-z][A-Za-z\-']{4,}\b",
  );

  /// Candidate answers in a sentence: numbers and meaningful words that are
  /// not at the very start of the sentence.
  static List<String> _terms(String sentence, Map<String, int> freq) {
    final out = <String>[];
    for (final m in _termRe.allMatches(sentence)) {
      if (m.start < 3) continue;
      final w = m[0]!.trim();
      final lower = w.toLowerCase();
      final isNumber = RegExp(r'^\d').hasMatch(w);
      if (!isNumber && (_stop.contains(lower) || !freq.containsKey(lower))) {
        continue;
      }
      if (!out.contains(w)) out.add(w);
    }
    return out;
  }

  static bool _isNumber(String s) => RegExp(r'^\d').hasMatch(s);

  @override
  Future<GeneratedQuiz> generate(QuizRequest request) async {
    final text = TextBudget.fit(request.text, maxChars: request.maxChars);
    final sentences = _sentences(text);
    final freq = _frequencies(text);

    // Pool of every candidate term in the document, used for distractors.
    final pool = <String>{};
    for (final s in sentences) {
      pool.addAll(_terms(s, freq));
    }
    if (sentences.isEmpty || pool.length < 5) {
      throw const QuizException(
        QuizErrorKind.generationFailed,
        'There is not enough text to build questions. Upload a file with more content, or add an AI key for better results.',
      );
    }

    // Score sentences by difficulty preference.
    final scored = <({String sentence, String answer, double score})>[];
    for (final s in sentences) {
      final terms = _terms(s, freq);
      if (terms.isEmpty) continue;
      // Easy: key concepts that recur in the document. Hard: rarer terms.
      terms.sort((a, b) {
        final fa = freq[a.toLowerCase()] ?? 1;
        final fb = freq[b.toLowerCase()] ?? 1;
        return request.difficulty == 3 ? fa.compareTo(fb) : fb.compareTo(fa);
      });
      final answer = terms.first;
      final f = freq[answer.toLowerCase()] ?? 1;
      final lengthBias = request.difficulty == 3
          ? s.length / 260
          : 1 - s.length / 300;
      final termBias = request.difficulty == 3 ? 1 / f : f.toDouble();
      scored.add((
        sentence: s,
        answer: answer,
        score: lengthBias + termBias * 0.2 + _random.nextDouble() * 0.3,
      ));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));

    final questions = <McqQuestion>[];
    final usedAnswers = <String>{};
    for (final c in scored) {
      if (questions.length >= request.count) break;
      if (!usedAnswers.add(c.answer.toLowerCase())) continue;

      final distractors = _pickDistractors(c.answer, pool, request.difficulty);
      if (distractors.length < 3) continue;

      final blank = c.sentence.replaceFirst(
        RegExp(RegExp.escape(c.answer), caseSensitive: false),
        '_____',
      );
      final options = [c.answer, ...distractors.take(3)]..shuffle(_random);
      final topicWord =
          (freq.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
              .firstWhere(
                (e) => c.sentence.toLowerCase().contains(e.key),
                orElse: () => const MapEntry('', 0),
              )
              .key;
      questions.add(
        McqQuestion(
          id: 'off${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}',
          subject: 'General',
          topic: topicWord.isEmpty
              ? request.sourceLabel
              : '${topicWord[0].toUpperCase()}${topicWord.substring(1)}',
          text: 'Which word or value best completes this statement?\n“$blank”',
          options: options,
          correct: options.indexOf(c.answer),
          explanation: 'The source says: “${c.sentence}”',
          difficulty: request.difficulty,
        ),
      );
    }

    if (questions.isEmpty) {
      throw const QuizException(
        QuizErrorKind.generationFailed,
        'Could not build questions from this text. Add an AI key for better results.',
      );
    }
    return GeneratedQuiz(
      title: request.sourceLabel,
      questions: questions,
      usedAi: false,
      notice: questions.length < request.count
          ? 'Offline mode built ${questions.length} of ${request.count} questions. Add an AI key for better, more varied questions.'
          : 'Offline mode: questions are fill-in-the-blank. Add an AI key for richer questions.',
    );
  }

  List<String> _pickDistractors(
    String answer,
    Set<String> pool,
    int difficulty,
  ) {
    final others = [
      for (final t in pool)
        if (t.toLowerCase() != answer.toLowerCase() &&
            _isNumber(t) == _isNumber(answer))
          t,
    ];
    if (others.length < 3) return const [];
    others.shuffle(_random);
    if (difficulty == 3) {
      // Hard: prefer lookalikes — similar length and the same first letter.
      others.sort((a, b) {
        int dist(String s) =>
            (s.length - answer.length).abs() +
            (s[0].toLowerCase() == answer[0].toLowerCase() ? 0 : 3);
        return dist(a).compareTo(dist(b));
      });
    } else if (difficulty == 1) {
      // Easy: prefer clearly different words.
      others.sort((a, b) {
        int dist(String s) =>
            -((s.length - answer.length).abs() +
                (s[0].toLowerCase() == answer[0].toLowerCase() ? 0 : 3));
        return dist(a).compareTo(dist(b));
      });
    }
    return others.take(3).toList();
  }
}
