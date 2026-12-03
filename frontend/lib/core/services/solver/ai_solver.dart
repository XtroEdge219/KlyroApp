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

  static const _scanPrompt =
      'This image shows a maths or science problem (printed or handwritten). '
      'Transcribe only the problem, exactly as written, as plain text. Write '
      'powers with ^ (x^2), roots as sqrt(…), fractions as a/b and keep '
      'equations on one line each. Do not solve it, do not explain and do not '
      'add commentary. If there is no readable problem, reply with exactly: '
      'NO_TEXT';

  static const _solvePrompt =
      'You are a careful maths and science tutor. Solve the student\'s '
      'problem step by step and reply with one JSON object only, shaped as '
      '{"title": "short name of the method", "topic": "Algebra | Calculus | '
      'Geometry | Trigonometry | Statistics | Physics | Chemistry | '
      'Arithmetic | Other", "steps": [{"explanation": "one short sentence", '
      '"expression": "the working for that step"}], "answer": "the final '
      'answer, short"}. Use at most $maxSteps steps. Write maths as plain '
      'readable text (x², √, ½, π, ×, ÷) and never use LaTeX or markdown. If '
      'the problem is ambiguous or not a solvable problem, reply with '
      '{"error": "one sentence saying what is missing"}.';

  /// Reads the problem out of a photo.
  Future<String> transcribe(QuizSourceFile image) async {
    final String raw;
    try {
      raw = await client.chat([
        AiMessage.user(
          _scanPrompt,
          images: [AiImage(image.bytes, image.mimeType)],
        ),
      ], temperature: 0);
    } on AiException catch (e) {
      throw SolverException(
        e.message,
        notConfigured: e.kind == AiErrorKind.notConfigured,
      );
    }
    final text = TextCleaner.clean(raw);
    if (text.isEmpty || text == 'NO_TEXT') {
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
