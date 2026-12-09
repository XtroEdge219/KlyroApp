import '../../../models/models.dart';
import 'ai_client.dart';

/// A nudge for one question that never gives the answer away.
class QuizHint {
  final String text;

  /// Written by the AI; otherwise it is the offline "rule one out" hint.
  final bool byAi;

  /// The wrong option the offline hint crosses out, or null.
  final int? ruledOut;

  const QuizHint(this.text, {this.byAi = false, this.ruledOut});
}

class QuizHints {
  QuizHints._();

  static const _letters = 'ABCDEFGH';

  /// An AI hint when [ai] is given and answers usefully, else [offline].
  /// Never throws.
  static Future<QuizHint> forQuestion(McqQuestion q, {AiClient? ai}) async {
    if (ai != null) {
      try {
        final text = _clean(
          await ai.chat(_prompt(q), temperature: 0.3, maxTokens: AiBudget.hint),
        );
        if (text.isNotEmpty && !_givesAway(text, q)) {
          return QuizHint(text, byAi: true);
        }
      } catch (_) {
        // No AI right now (offline, quota, error): the offline hint still helps.
      }
    }
    return offline(q);
  }

  /// Rules out one wrong option, picked the same way every time for [q].
  static QuizHint offline(McqQuestion q) {
    final wrong = [
      for (var i = 0; i < q.options.length; i++)
        if (i != q.correct) i,
    ];
    if (wrong.isEmpty) {
      return const QuizHint('Read each option carefully against the question.');
    }
    final seed = q.id.codeUnits.fold<int>(0, (a, c) => a + c);
    final pick = wrong[seed % wrong.length];
    final letter = pick < _letters.length ? _letters[pick] : '${pick + 1}';
    return QuizHint('It isn’t $letter: “${q.options[pick]}”.', ruledOut: pick);
  }

  static List<AiMessage> _prompt(McqQuestion q) => [
    const AiMessage.system(
      'You give a student ONE short hint (at most 2 sentences, under 40 words) '
      'for a multiple-choice question. Point them to the idea they need. '
      'Never state, quote or paraphrase the correct option, never name an '
      'option letter, and never say which options are wrong. Plain text only.',
    ),
    AiMessage.user(
      'Question: ${q.text}\n'
      'Options:\n${[for (var i = 0; i < q.options.length; i++) '- ${q.options[i]}'].join('\n')}\n'
      'Correct answer (keep secret): ${q.options[q.correct]}\n'
      'Topic: ${q.topic}',
    ),
  ];

  static String _clean(String raw) {
    var t = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    t = t.replaceFirst(RegExp(r'^(hint|tip)\s*:\s*', caseSensitive: false), '');
    if (t.startsWith('"') && t.endsWith('"') && t.length > 1) {
      t = t.substring(1, t.length - 1).trim();
    }
    return t.length > 280 ? '${t.substring(0, 277).trimRight()}…' : t;
  }

  /// True when [hint] quotes the correct option outright.
  static bool _givesAway(String hint, McqQuestion q) {
    final answer = q.options[q.correct].trim().toLowerCase();
    return answer.length >= 4 && hint.toLowerCase().contains(answer);
  }
}
