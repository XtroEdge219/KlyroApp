import 'dart:convert';

import '../math_solver.dart';
import '../quiz/ai_client.dart';
import '../quiz/quiz_source_file.dart';
import '../quiz/text_extraction.dart';

/// Something went wrong asking the AI. The message is safe to show as-is.
class SolverException implements Exception {
  final String message;

  /// The AI is not set up (as opposed to a failed request).
  final bool notConfigured;
  const SolverException(this.message, {this.notConfigured = false});

  @override
  String toString() => 'SolverException: $message';
}

/// Uses the configured AI for what the built-in engine cannot do: reading a
/// photographed problem and solving word problems or topics it does not know.
class AiSolver {
  final AiClient client;
  const AiSolver(this.client);

  static const int maxSteps = 12;
  static const int maxProblemChars = 2000;

  // Deliberately broad: a narrower "maths or science problem" prompt made the
  // model answer NO_TEXT for theory questions, notes and photos of screens.
  // The student checks the text before solving, so a near miss is fine.
  static const _scanPrompt =
      'Read the question or problem in this photo. It can be from any '
      'subject, printed, handwritten or on a screen, in any language. '
      'Transcribe it exactly as written, as plain text: the question, its '
      'given values and any answer options. Leave out page numbers, headings, '
      'app buttons and other text around it. Write powers with ^ (x^2), roots '
      'as sqrt(…), fractions as a/b, and keep each equation on one line. Do '
      'not solve it, do not explain it and do not add commentary. If there is '
      'no clear question, transcribe the main readable text instead. Only if '
      'the photo has no readable text at all, reply with exactly: NO_TEXT';

  /// The model's "nothing here" answer, also when wrapped in quotes, code
  /// fences or followed by a full stop.
  static final _noText = RegExp(
    r'^[\s`"*.]*NO[_ ]TEXT[\s`"*.]*$',
    caseSensitive: false,
  );

  /// Markdown code fences some models put around a transcription.
  static String _unfence(String text) {
    final m = RegExp(r'^```[\w-]*\n([\s\S]*?)\n?```$').firstMatch(text);
    return m == null ? text : m.group(1)!.trim();
  }

  static const _solvePrompt =
      'You are a careful maths and science tutor. Solve the student\'s '
      'problem step by step and reply with one JSON object only, shaped as '
      '{"title": "short name of the method", "topic": "Algebra | Calculus | '
      'Geometry | Trigonometry | Statistics | Physics | Chemistry | '
      'Arithmetic | Other", "steps": [{"explanation": "one short sentence", '
      '"expression": "the working for that step"}], "answer": "the final '
      'answer, short"}. Use at most $maxSteps steps. Write maths as plain '
      'readable text (x², √, ½, π, ×, ÷) and never use LaTeX or markdown. '
      'The input comes from a calculator keypad: sin⁻¹ is inverse sine, log '
      'is base 10, ln is natural log, root(n, x) is the nth root, abs() is '
      'absolute value, nCr(n, r) and nPr(n, r) are combinations and '
      'permutations, and angles are in degrees unless "rad" or π is used. If '
      'the problem is ambiguous or not a solvable problem, reply with '
      '{"error": "one sentence saying what is missing"}.';

  /// Reads the problem out of a photo.
  Future<String> transcribe(QuizSourceFile image) async {
    final String raw;
    try {
      raw = await client.chat(
        [
          AiMessage.user(
            _scanPrompt,
            images: [AiImage(image.bytes, image.mimeType)],
          ),
        ],
        temperature: 0,
        maxTokens: AiBudget.scan,
      );
    } on AiException catch (e) {
      throw SolverException(
        e.message,
        notConfigured: e.kind == AiErrorKind.notConfigured,
      );
    }
    final text = _unfence(TextCleaner.clean(raw));
    if (text.isEmpty || _noText.hasMatch(text)) {
      throw const SolverException(
        'No problem could be read from that photo. Try a sharper, well-lit shot of just the problem.',
      );
    }
    return text.length > maxProblemChars
        ? text.substring(0, maxProblemChars).trimRight()
        : text;
  }

  /// A worked solution from the model, shaped like the built-in engine's.
  Future<SolveResult> solve(String problem) async {
    final String raw;
    try {
      raw = await client.chat(
        [const AiMessage.system(_solvePrompt), AiMessage.user(problem)],
        json: true,
        temperature: 0.2,
        maxTokens: AiBudget.solve,
      );
    } on AiException catch (e) {
      throw SolverException(
        e.message,
        notConfigured: e.kind == AiErrorKind.notConfigured,
      );
    }
    return parse(problem, raw);
  }

  /// Turns the model's reply into a [SolveResult]; tolerant of code fences and
  /// prose around the JSON.
  static SolveResult parse(String problem, String raw) {
    const unreadable = SolverException(
      'The AI gave an answer that could not be understood. Try again.',
    );
    final s = raw
        .trim()
        .replaceAll(RegExp(r'^```[a-zA-Z]*\s*'), '')
        .replaceAll(RegExp(r'\s*```$'), '');
    Object? decoded;
    try {
      decoded = jsonDecode(s);
    } catch (_) {
      final a = s.indexOf('{');
      final b = s.lastIndexOf('}');
      if (a == -1 || b <= a) throw unreadable;
      try {
        decoded = jsonDecode(s.substring(a, b + 1));
      } catch (_) {
        throw unreadable;
      }
    }
    if (decoded is! Map) throw unreadable;

    final error = _str(decoded['error']);
    if (error.isNotEmpty) throw SolverException(error);

    final answer = _str(decoded['answer']);
    final stepsRaw = decoded['steps'];
    final steps = <SolveStep>[];
    if (stepsRaw is List) {
      for (final e in stepsRaw) {
        if (e is! Map) continue;
        final explanation = _str(e['explanation']);
        final expression = _str(e['expression']);
        if (explanation.isEmpty && expression.isEmpty) continue;
        steps.add(
          SolveStep(
            explanation.isEmpty ? 'Work it out' : explanation,
            expression,
          ),
        );
        if (steps.length >= maxSteps) break;
      }
    }
    if (answer.isEmpty || steps.isEmpty) throw unreadable;

    final title = _str(decoded['title']);
    final topic = _str(decoded['topic']);
    return SolveResult(
      problem: problem,
      title: title.isEmpty ? 'Worked solution' : title,
      topic: topic.isEmpty ? 'Other' : topic,
      steps: steps,
      answer: answer,
      byAi: true,
    );
  }

  static String _str(Object? v) => v is String ? v.trim() : '';
}
