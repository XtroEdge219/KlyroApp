/// Deterministic, fully offline "Demo AI" used by the student chat and the
/// library upload flow. Nothing here calls a network or a real model: answers
/// come from a small built-in knowledge base plus the user's own document
/// metadata (title, summary, topics), so demos feel real but stay honest.
library;

import '../../models/models.dart';
import '../data/question_bank.dart';

/// One generated chat answer.
class StudyAiReply {
  final String text;

  /// Null for small talk (no source badge shown).
  final AnswerSource? source;
  final List<String> citations;

  const StudyAiReply(this.text, {this.source, this.citations = const []});
}

/// A flashcard proposal (front / back).
class StudyCard {
  final String front;
  final String back;
  const StudyCard(this.front, this.back);
}

class _Fact {
  final String id;
  final String subject;
  final String title;
  final List<String> keywords;
  final String answer;
  final String simple;
  final List<String> examples;
  final List<StudyCard> cards;

  const _Fact({
    required this.id,
    required this.subject,
    required this.title,
    required this.keywords,
    required this.answer,
    required this.simple,
    required this.examples,
    required this.cards,
  });
}

class StudyAi {
  StudyAi._();

  // ───────────────────────── Public API ─────────────────────────

  /// Builds an answer for [question].
  ///
  /// * [doc] is the document the chat is scoped to (null = general chat, in
  ///   which case [allDocs] are searched for grounding).
  /// * [groundedOnly] mirrors `AppSettings.groundedAnswersOnly`.
  static StudyAiReply reply({
    required String question,
    LibraryDoc? doc,
    List<LibraryDoc> allDocs = const [],
    bool groundedOnly = true,
    bool forceGeneral = false,
  }) {
    final q = question.trim();
    final lower = q.toLowerCase();

    // Small talk.
    if (RegExp(r'^(hi|hello|hey|yo|good (morning|afternoon|evening))\b')
            .hasMatch(lower) &&
        lower.split(RegExp(r'\s+')).length <= 4) {
      return StudyAiReply(
        doc == null
            ? 'Hi! I am the StudyBuddy Demo AI. Ask me about a topic, or open '
                  'a document from your library to get answers grounded in your notes.'
            : 'Hi! Ask me anything about “${doc.title}” and I will answer from '
                  'your notes with page references.',
      );
    }
    if (RegExp(r'^(thanks|thank you|thx|cheers)\b').hasMatch(lower)) {
      return const StudyAiReply(
        'You are welcome. Want me to turn that into flashcards or a short quiz?',
      );
    }

    // Document-level intents.
    final scope = doc;
    if (scope != null && !forceGeneral) {
      if (RegExp(
        r'summar|overview|what is this (document|doc|file) about|main topics|key points|outline',
      ).hasMatch(lower)) {
        return StudyAiReply(
          _docOverview(scope),
          source: AnswerSource.notes,
          citations: _citations(scope, 'overview'),
        );
      }
    }

    final fact = _findFact(lower);
    final tokens = _contentTokens(lower);

    // Which document (if any) grounds this question?
    LibraryDoc? grounding;
    if (!forceGeneral) {
      if (scope != null) {
        if (_docMatches(scope, tokens, fact)) grounding = scope;
      } else {
        for (final d in allDocs) {
          if (_docMatches(d, tokens, fact)) {
            grounding = d;
            break;
          }
        }
      }
    }

    if (grounding != null) {
      final g = grounding;
      final String body;
      final passages = bestPassages(g, tokens);
      if (passages.isNotEmpty) {
        body = 'From “${g.title}”: ${passages.map((p) => p.text).join(' ')}';
        return StudyAiReply(
          body,
          source: AnswerSource.notes,
          citations: [
            for (final page in {
              for (final p in passages) p.page,
            }.toList()..sort())
              '${g.title} · p. $page',
          ],
        );
      }
      if (fact != null) {
        body = 'From your notes on ${fact.title.toLowerCase()}: ${fact.answer}';
      } else {
        final hit = tokens.firstWhere(
          (t) => _docCorpus(g).contains(t),
          orElse: () => g.topics.isNotEmpty ? g.topics.first : g.title,
        );
        body =
            'Your notes in “${g.title}” cover “$hit”. '
            '${g.summary.isEmpty ? 'Related topics: ${g.topics.join(', ')}.' : g.summary}'
            '${g.topics.isEmpty ? '' : ' Related topics: ${g.topics.join(', ')}.'}';
      }
      return StudyAiReply(
        body,
        source: AnswerSource.notes,
        citations: _citations(g, fact?.id ?? tokens.join(' ')),
      );
    }

    // Not found in notes.
    if (scope != null && groundedOnly && !forceGeneral) {
      return StudyAiReply(
        'I could not find anything about that in “${scope.title}”. '
        'Grounded answers is on, so I only answer from your notes. '
        'Would you like me to answer from general knowledge instead?',
        source: AnswerSource.notFound,
      );
    }

    return general(question);
  }

  /// A general-knowledge answer that ignores any document.
  static StudyAiReply general(String question) {
    final fact = _findFact(question.toLowerCase());
    if (fact != null) {
      return StudyAiReply(fact.answer, source: AnswerSource.general);
    }
    return const StudyAiReply(
      'Demo AI works offline with a small built-in knowledge base, so I do '
      'not have a detailed answer for that. Try a key term such as '
      '“superposition”, “mitochondria”, “integration by parts” or “binary '
      'search”, or add your notes to the library so I can ground answers in them.',
      source: AnswerSource.general,
    );
  }

  /// Re-explains [lastAnswer] (the reply to [question]) in plainer words.
  static String simplify(String question, String lastAnswer) {
    final fact = _findFact(question.toLowerCase());
    if (fact != null) return 'In simple terms: ${fact.simple}';
    final sentences = _sentences(lastAnswer);
    if (sentences.isEmpty) return 'In simple terms: $lastAnswer';
    final first = sentences.first;
    final rest = sentences.length > 1 ? ' ${sentences[1]}' : '';
    return 'In simple terms, the main idea is this: $first$rest\n\n'
        'If one part is still unclear, tell me which word or step and I will '
        'break it down further.';
  }

  /// Worked examples for the topic of [question].
  static String examples(String question, {LibraryDoc? doc}) {
    final fact = _findFact(question.toLowerCase());
    if (fact != null) {
      return 'Here are some examples:\n${fact.examples.map((e) => '• $e').join('\n')}';
    }
    final topics = doc?.topics ?? const <String>[];
    if (topics.isNotEmpty) {
      return 'Here is how to practise this idea:\n'
          '• Pick one concrete case from “${doc!.title}” and work through it step by step.\n'
          '• Explain ${topics.first} in your own words, then compare with your notes.\n'
          '• Try a past-paper style question on ${topics.length > 1 ? topics[1] : topics.first}.';
    }
    return 'Here is how to practise this idea:\n'
        '• Pick one concrete case and work through it step by step.\n'
        '• Explain it in your own words, then compare with your notes.';
  }

  /// Flashcards derived from an answer. Uses curated cards when the topic is
  /// known, otherwise falls back to sentences of [answer].
  static List<StudyCard> flashcardsFrom({
    required String question,
    required String answer,
    int max = 3,
  }) {
    final fact = _findFact(question.toLowerCase());
    if (fact != null) return fact.cards.take(max).toList();
    final topic = _topicLabel(question);
    final sentences = _sentences(answer)
        .where((s) => s.length > 20)
        .take(max)
        .toList();
    return [
      for (var i = 0; i < sentences.length; i++)
        StudyCard(
          i == 0
              ? 'What is the key idea of $topic?'
              : 'Key point ${i + 1} about $topic',
          sentences[i],
        ),
    ];
  }

  /// Flashcards for a whole library document (one per topic where possible).
  static List<StudyCard> flashcardsForDoc(LibraryDoc doc, {int max = 4}) {
    final out = <StudyCard>[];
    for (final t in doc.topics) {
      final own = bestPassages(doc, [t.toLowerCase()], max: 1);
      if (own.isNotEmpty) {
        out.add(
          StudyCard('What does “${doc.title}” say about $t?', own.first.text),
        );
        if (out.length >= max) break;
        continue;
      }
      final fact = _findFact(t.toLowerCase());
      if (fact != null && fact.cards.isNotEmpty) {
        out.add(fact.cards.first);
      } else {
        out.add(
          StudyCard(
            'What should you remember about $t in ${doc.title}?',
            doc.summary.isEmpty ? 'Review the section on $t.' : doc.summary,
          ),
        );
      }
      if (out.length >= max) break;
    }
    if (out.isEmpty) {
      out.add(
        StudyCard(
          'What is ${doc.title} about?',
          doc.summary.isEmpty ? 'A ${doc.subject} document.' : doc.summary,
        ),
      );
    }
    return out;
  }

  /// Opening suggestions for an empty chat.
  static List<String> suggestedPrompts(LibraryDoc? doc) {
    if (doc == null) {
      return const [
        'Explain superposition of waves',
        'How do mitochondria make ATP?',
        'What is integration by parts?',
        'How does binary search work?',
      ];
    }
    final topics = doc.topics;
    return [
      'Summarize this document',
      if (topics.isNotEmpty) 'Explain ${topics.first.toLowerCase()}',
      if (topics.length > 1)
        'What are the key points of ${topics[1].toLowerCase()}?',
      if (topics.length > 2) 'How does ${topics[2].toLowerCase()} work?',
    ];
  }

  /// Excerpt shown when a citation chip is tapped (simulated preview).
  static String excerptFor(LibraryDoc? doc, String citation) {
    if (doc == null) {
      return 'This document is no longer in your library, so the excerpt is unavailable.';
    }
    final page = int.tryParse(
      RegExp(r'p\. (\d+)').firstMatch(citation)?.group(1) ?? '',
    );
    final real = page == null ? '' : pageExcerpt(doc, page);
    if (real.isNotEmpty) return '“…$real…”';
    final topics = doc.topics.isEmpty
        ? ''
        : ' Topics on this page: ${doc.topics.join(', ')}.';
    final summary = doc.summary.isEmpty
        ? 'Study notes for ${doc.subject}.'
        : doc.summary;
    return '“…$summary…”$topics';
  }

  /// MCQs for a document / subject from the offline bank.
  static List<McqQuestion> questionsFor({
    String? subject,
    List<String> topics = const [],
    int count = 5,
  }) {
    var pool = QuestionBank.all.where((q) => q.subject == subject).toList();
    if (pool.isEmpty) return QuestionBank.pick(count: count);
    final lowTopics = topics.map((t) => t.toLowerCase()).toList();
    bool hit(McqQuestion q) {
      final t = q.topic.toLowerCase();
      return lowTopics.any((x) => x.contains(t) || t.contains(x));
    }

    pool = [...pool.where(hit), ...pool.where((q) => !hit(q))];
    return pool.take(count).toList();
  }

  /// MCQs for one weak topic (padded with the same subject if needed).
  static List<McqQuestion> questionsForTopic(String topic, {int count = 5}) {
    final exact = QuestionBank.all.where((q) => q.topic == topic).toList();
    if (exact.isEmpty) return QuestionBank.pick(count: count);
    if (exact.length >= count) return exact.take(count).toList();
    final subject = exact.first.subject;
    final extra = QuestionBank.all
        .where((q) => q.subject == subject && q.topic != topic)
        .take(count - exact.length);
    return [...exact, ...extra];
  }

  // ───────────────────── Document analysis (upload) ─────────────────────

  /// Short summary (first two sentences, capped) of pasted [text].
  static String summarize(String text) {
    final clean = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) return '';
    final sentences = _sentences(clean);
    var out = sentences.take(2).join(' ');
    if (out.length > 240) out = '${out.substring(0, 237).trimRight()}…';
    return out;
  }

  /// Most frequent meaningful words of [text] (title words first).
  static List<String> extractTopics(
    String text, {
    String title = '',
    int max = 5,
  }) {
    final counts = <String, int>{};
    final order = <String>[];
    void feed(String source, int weight) {
      for (final m in RegExp(r"[A-Za-z][A-Za-z\-']{3,}").allMatches(source)) {
        final w = m.group(0)!.toLowerCase();
        if (_stop.contains(w) || w.length < 5) continue;
        if (!counts.containsKey(w)) order.add(w);
        counts[w] = (counts[w] ?? 0) + weight;
      }
    }

    feed(title, 3);
    feed(text, 1);
    order.sort((a, b) {
      final c = counts[b]!.compareTo(counts[a]!);
      return c != 0 ? c : order.indexOf(a).compareTo(order.indexOf(b));
    });
    return [
      for (final w in order.take(max)) w[0].toUpperCase() + w.substring(1),
    ];
  }

  /// Summary for files we cannot really read in the demo.
  static String simulatedSummary(String title, String subject) =>
      'Study material “$title” for $subject. Summary generated by Demo AI '
      'from the title and subject; upload real text for a content-based summary.';

  static List<String> defaultTopicsFor(String subject, {String title = ''}) {
    final fromTitle = extractTopics('', title: title, max: 3);
    final base = switch (subject.toLowerCase()) {
      'physics' => ['Waves', 'Forces', 'Energy'],
      'mathematics' => ['Algebra', 'Calculus', 'Functions'],
      'biology' => ['Cells', 'Genetics', 'Metabolism'],
      'computer science' => ['Algorithms', 'Data structures', 'Complexity'],
      _ => ['Key concepts', 'Definitions', 'Worked examples'],
    };
    final out = <String>[...fromTitle];
    for (final b in base) {
      if (out.length >= 4) break;
      if (!out.any((o) => o.toLowerCase() == b.toLowerCase())) out.add(b);
    }
    return out;
  }

  /// Approximate page count for pasted text.
  static int pagesForText(String text) {
    final words = text.trim().isEmpty
        ? 0
        : text.trim().split(RegExp(r'\s+')).length;
    return (words / 250).ceil().clamp(1, 999);
  }

  /// Best-effort subject guess from a title or pasted text.
  static String? guessSubject(String text) {
    final l = text.toLowerCase();
    if (RegExp(r'physic|wave|force|optic|mechanic|quantum').hasMatch(l))
      return 'Physics';
    if (RegExp(r'calcul|algebra|math|geometry|integra|derivativ').hasMatch(l))
      return 'Mathematics';
    if (RegExp(r'biolog|cell|genetic|dna|organism|photosynth').hasMatch(l))
      return 'Biology';
    if (RegExp(r'comput|algorithm|program|software|data structure').hasMatch(l))
      return 'Computer Science';
    return null;
  }

  static final _subjectCues = <String, RegExp>{
    'Physics': RegExp(
      r'\b(physic\w*|wave\w*|force\w*|optic\w*|mechanic\w*|quantum|velocity|momentum|thermodynamic\w*|electric\w*|magnet\w*|newton\w*|gravit\w*|energy)\b',
    ),
    'Mathematics': RegExp(
      r'\b(calcul\w*|algebra\w*|math\w*|geometr\w*|integra\w*|derivativ\w*|equation\w*|theorem\w*|matri\w*|vector\w*|probabilit\w*|polynomial\w*)\b',
    ),
    'Chemistry': RegExp(
      r'\b(chemi\w*|molecul\w*|reaction\w*|organic|periodic table|acid\w*|compound\w*|bond\w*|electron\w*|oxidation|solution\w*)\b',
    ),
    'Biology': RegExp(
      r'\b(biolog\w*|cell\w*|genetic\w*|dna|rna|organism\w*|photosynth\w*|evolution\w*|protein\w*|mitochondri\w*|ecosystem\w*)\b',
    ),
    'Computer Science': RegExp(
      r'\b(comput\w*|algorithm\w*|program\w*|software|data structure\w*|database\w*|function\w*|recursion|network\w*|binary|compiler\w*)\b',
    ),
    'History': RegExp(
      r'\b(histor\w*|empire\w*|revolution\w*|century|war|dynasty|treaty|colonial\w*|ancient|medieval)\b',
    ),
    'Economics': RegExp(
      r'\b(econom\w*|market\w*|inflation|supply|demand|gdp|fiscal|monetary|trade|price\w*)\b',
    ),
  };

  /// Subject whose vocabulary shows up most in [text] (only the start is
  /// read), or null when nothing stands out.
  static String? guessSubjectScored(String text) {
    final sample = text.length > 6000 ? text.substring(0, 6000) : text;
    final lower = sample.toLowerCase();
    String? best;
    var bestScore = 0;
    var second = 0;
    for (final e in _subjectCues.entries) {
      final n = e.value.allMatches(lower).length;
      if (n > bestScore) {
        second = bestScore;
        bestScore = n;
        best = e.key;
      } else if (n > second) {
        second = n;
      }
    }
    // Short text needs one clear hit; long text needs a clear winner.
    final need = lower.length > 400 ? 3 : 1;
    if (best == null || bestScore < need || bestScore == second) return null;
    return best;
  }

  // ───────────────────── Answering from the real text ─────────────────────

  /// Sentences and paragraphs of [text], each trimmed to a readable length.
  static List<String> _passagesOf(String text) {
    final flat = text
        .replaceAll(RegExp(r'(?<!\n)\n(?!\n)'), ' ')
        .replaceAll(RegExp(r'[ \t]+'), ' ');
    final out = <String>[];
    for (final part in flat.split(RegExp(r'(?<=[.!?])\s+|\n{2,}'))) {
      final t = part.trim();
      if (t.length < 25) continue;
      out.add(t.length > 360 ? '${t.substring(0, 357).trimRight()}…' : t);
    }
    return out;
  }

  /// The passages of [doc]'s own text that best match [tokens], each with the
  /// page it sits on (estimated from its position in the text).
  static List<({String text, int page})> bestPassages(
    LibraryDoc doc,
    List<String> tokens, {
    int max = 2,
  }) {
    if (doc.content.isEmpty || tokens.isEmpty) return const [];
    final passages = _passagesOf(doc.content);
    if (passages.isEmpty) return const [];
    final scored = <(int, int)>[]; // (score, index)
    for (var i = 0; i < passages.length; i++) {
      final lower = passages[i].toLowerCase();
      var score = 0;
      for (final t in tokens) {
        if (lower.contains(t)) score++;
      }
      if (score > 0) scored.add((score, i));
    }
    if (scored.isEmpty) return const [];
    scored.sort(
      (a, b) => b.$1 != a.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2),
    );
    final picked = scored.take(max).toList()
      ..sort((a, b) => a.$2.compareTo(b.$2));
    final pages = doc.pages < 1 ? 1 : doc.pages;
    return [
      for (final (_, i) in picked)
        (
          text: passages[i],
          page: (i * pages ~/ passages.length + 1).clamp(1, pages),
        ),
    ];
  }

  /// The stretch of [doc]'s text that sits on [page].
  static String pageExcerpt(LibraryDoc doc, int page) {
    final passages = _passagesOf(doc.content);
    if (passages.isEmpty) return '';
    final pages = doc.pages < 1 ? 1 : doc.pages;
    final lo = ((page - 1) * passages.length / pages).floor();
    var hi = (page * passages.length / pages).ceil();
    if (hi <= lo) hi = lo + 1;
    return passages
        .sublist(lo.clamp(0, passages.length - 1), hi.clamp(1, passages.length))
        .take(3)
        .join(' ');
  }

  // ───────────────────────── Internals ─────────────────────────

  static String _docOverview(LibraryDoc d) {
    final summary = d.summary.isEmpty
        ? '“${d.title}” is a ${d.subject} document of ${d.pages} pages.'
        : d.summary;
    final topics = d.topics.isEmpty
        ? ''
        : '\n\nKey topics: ${d.topics.join(', ')}.';
    return 'Here is an overview of “${d.title}”: $summary$topics';
  }

  static List<String> _citations(LibraryDoc d, String seed) {
    final pages = d.pages < 1 ? 1 : d.pages;
    var sum = 7;
    for (final c in seed.codeUnits) {
      sum = (sum * 31 + c) % 100003;
    }
    final p1 = sum % pages + 1;
    if (pages == 1) return ['${d.title} · p. 1'];
    final p2 = p1 < pages ? p1 + 1 : p1 - 1;
    final lo = p1 < p2 ? p1 : p2;
    final hi = p1 < p2 ? p2 : p1;
    return ['${d.title} · p. $lo', '${d.title} · p. $hi'];
  }

  static String _docCorpus(LibraryDoc d) =>
      '${d.title} ${d.summary} ${d.topics.join(' ')} ${d.subject} ${d.content}'
          .toLowerCase();

  static bool _docMatches(LibraryDoc d, List<String> tokens, _Fact? fact) {
    final corpus = _docCorpus(d);
    if (fact != null) {
      for (final k in fact.keywords) {
        if (corpus.contains(k)) return true;
      }
      return false;
    }
    for (final t in tokens) {
      if (corpus.contains(t)) return true;
    }
    return false;
  }

  static _Fact? _findFact(String lower) {
    _Fact? best;
    var bestScore = 0;
    for (final f in _facts) {
      var score = 0;
      for (final k in f.keywords) {
        if (lower.contains(k)) score += k.length;
      }
      if (score > bestScore) {
        bestScore = score;
        best = f;
      }
    }
    return best;
  }

  /// Searchable words of a question (lower-case, stop words removed).
  static List<String> contentTokens(String question) =>
      _contentTokens(question.toLowerCase());

  static List<String> _contentTokens(String lower) {
    final out = <String>[];
    for (final m in RegExp(r"[a-z][a-z\-']+").allMatches(lower)) {
      var w = m.group(0)!;
      if (w.length < 4 || _stop.contains(w)) continue;
      if (w.length > 4 && w.endsWith('s')) w = w.substring(0, w.length - 1);
      if (!out.contains(w)) out.add(w);
    }
    return out;
  }

  static List<String> _sentences(String text) => text
      .replaceAll('\n', ' ')
      .split(RegExp(r'(?<=[.!?])\s+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  static String _topicLabel(String question) {
    final f = _findFact(question.toLowerCase());
    if (f != null) return f.title.toLowerCase();
    final t = _contentTokens(question.toLowerCase());
    return t.isEmpty ? 'this topic' : t.take(2).join(' ');
  }

  static const Set<String> _stop = {
    'about',
    'above',
    'after',
    'again',
    'also',
    'answer',
    'because',
    'been',
    'before',
    'being',
    'between',
    'could',
    'does',
    'document',
    'doing',
    'during',
    'each',
    'explain',
    'file',
    'from',
    'give',
    'have',
    'having',
    'here',
    'into',
    'just',
    'know',
    'like',
    'make',
    'more',
    'most',
    'much',
    'need',
    'note',
    'notes',
    'only',
    'other',
    'over',
    'please',
    'should',
    'some',
    'tell',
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
    'using',
    'very',
    'want',
    'what',
    'when',
    'where',
    'which',
    'while',
    'will',
    'with',
    'would',
    'your',
    'work',
    'works',
    'chapter',
    'describe',
    'define',
    'difference',
    'simple',
    'simply',
    'example',
    'examples',
    'means',
    'meaning',
    'understand',
    'topic',
    'topics',
    'show',
    'write',
    'study',
    'learn',
    'help',
    'can',
    'how',
    'why',
    'who',
    'the',
    'and',
    'are',
    'for',
    'you',
    'its',
    'was',
    'were',
    'any',
    'use',
    'used',
  };

  static const List<_Fact> _facts = [
    _Fact(
      id: 'waves',
      subject: 'Physics',
      title: 'Waves',
      keywords: ['wave', 'wavelength', 'frequency', 'amplitude'],
      answer:
          'A wave transfers energy from place to place without transporting '
          'matter. Its key quantities are amplitude (maximum displacement), '
          'wavelength λ (distance between successive crests), frequency f '
          '(cycles per second, in hertz) and speed v, linked by v = f λ. '
          'Transverse waves oscillate at right angles to their direction of '
          'travel; longitudinal waves oscillate along it.',
      simple:
          'A wave is a ripple that carries energy while the material itself '
          'mostly just wobbles in place. Faster wiggling means shorter '
          'ripples, and v = f λ ties speed, frequency and wavelength together.',
      examples: [
        'A 50 Hz wave with a 6 m wavelength travels at v = 50 × 6 = 300 m/s.',
        'Sound is a longitudinal wave: air particles shift back and forth along the direction the sound travels.',
        'A wave on a rope is transverse: the rope moves up and down while the pulse moves along it.',
      ],
      cards: [
        StudyCard(
          'What is the wave speed equation?',
          'v = f λ — speed equals frequency times wavelength.',
        ),
        StudyCard(
          'How do transverse and longitudinal waves differ?',
          'Transverse waves oscillate perpendicular to the direction of travel; longitudinal waves oscillate parallel to it.',
        ),
        StudyCard('What does a wave transfer?', 'Energy, not matter.'),
      ],
    ),
    _Fact(
      id: 'superposition',
      subject: 'Physics',
      title: 'Superposition',
      keywords: ['superposition', 'superpose'],
      answer:
          'The principle of superposition says that when two or more waves '
          'overlap, the resulting displacement at each point is the sum of the '
          'individual displacements. Waves pass through each other '
          'unchanged afterwards. This is what produces interference patterns '
          'and standing waves.',
      simple:
          'When two waves meet, you just add them up point by point. A crest '
          'meeting a crest gets taller, a crest meeting a trough cancels out, '
          'and afterwards each wave carries on as if nothing happened.',
      examples: [
        'Two pulses of +2 cm and +3 cm overlapping give a combined displacement of +5 cm at that point.',
        'Noise-cancelling headphones add a wave that is the exact opposite of the noise, so the sum is nearly zero.',
      ],
      cards: [
        StudyCard(
          'How do overlapping waves combine?',
          'When waves overlap, the resultant displacement is the sum of the individual displacements at each point.',
        ),
        StudyCard(
          'What happens to waves after they pass through each other?',
          'They continue unchanged, as if the other wave was never there.',
        ),
        StudyCard(
          'Which phenomena rely on superposition?',
          'Interference patterns and standing waves.',
        ),
      ],
    ),
    _Fact(
      id: 'interference',
      subject: 'Physics',
      title: 'Interference',
      keywords: [
        'interference',
        'constructive',
        'destructive',
        'double slit',
        'double-slit',
      ],
      answer:
          'Interference is the superposition of coherent waves. Where crests '
          'meet crests (path difference of a whole number of wavelengths) the '
          'result is constructive interference and a larger amplitude; where '
          'crests meet troughs (an odd number of half-wavelengths) it is '
          'destructive interference and the waves cancel. Young’s double-slit '
          'experiment shows this as bright and dark fringes.',
      simple:
          'Interference is what happens when two matching waves overlap: in '
          'some places they boost each other (bright or loud), in others they '
          'cancel (dark or quiet).',
      examples: [
        'Bright and dark fringes on a screen behind two narrow slits in Young’s experiment.',
        'Quiet spots in a room where sound waves from two speakers cancel.',
      ],
      cards: [
        StudyCard(
          'When does constructive interference occur?',
          'When the path difference is a whole number of wavelengths, so crests meet crests.',
        ),
        StudyCard(
          'When does destructive interference occur?',
          'When the path difference is an odd number of half-wavelengths, so crests meet troughs.',
        ),
        StudyCard(
          'What does Young’s double-slit experiment show?',
          'Light behaves as a wave, producing alternating bright and dark interference fringes.',
        ),
      ],
    ),
    _Fact(
      id: 'diffraction',
      subject: 'Physics',
      title: 'Diffraction',
      keywords: ['diffraction', 'diffract'],
      answer:
          'Diffraction is the spreading of a wave as it passes through a gap '
          'or around an obstacle. It is most noticeable when the gap is about '
          'the same size as the wavelength, which is why you can hear around '
          'a corner but not see around it.',
      simple:
          'Waves bend and spread out after squeezing through a small opening. '
          'The smaller the gap compared with the wavelength, the more they spread.',
      examples: [
        'Water waves fanning out after passing through a narrow harbour entrance.',
        'Hearing someone talk around a corner because sound wavelengths are comparable to the doorway.',
      ],
      cards: [
        StudyCard(
          'What is diffraction?',
          'The spreading of a wave as it passes through a gap or around an obstacle.',
        ),
        StudyCard(
          'When is diffraction most noticeable?',
          'When the gap is about the same size as the wavelength.',
        ),
      ],
    ),
    _Fact(
      id: 'newton',
      subject: 'Physics',
      title: 'Newton’s laws',
      keywords: ['newton', 'inertia', 'f = ma', 'f=ma', 'net force'],
      answer:
          'Newton’s first law: an object keeps its state of motion unless a '
          'resultant force acts on it. Second law: the resultant force equals '
          'mass times acceleration, F = m a. Third law: when A exerts a force '
          'on B, B exerts an equal and opposite force on A.',
      simple:
          'Things keep doing what they are doing until pushed (1st law). A '
          'bigger push gives more acceleration, and heavier things accelerate '
          'less (F = m a). Every push has an equal push back (3rd law).',
      examples: [
        'A 2 kg trolley pushed with a 6 N net force accelerates at a = F / m = 3 m/s².',
        'A rocket pushes gas backwards and the gas pushes the rocket forwards (third law).',
      ],
      cards: [
        StudyCard(
          'State Newton’s second law.',
          'The resultant force on an object equals its mass times its acceleration: F = m a.',
        ),
        StudyCard(
          'State Newton’s first law.',
          'An object stays at rest or moves at constant velocity unless a resultant force acts on it.',
        ),
        StudyCard(
          'State Newton’s third law.',
          'If A exerts a force on B, B exerts an equal and opposite force on A.',
        ),
      ],
    ),
    _Fact(
      id: 'ohm',
      subject: 'Physics',
      title: 'Ohm’s law',
      keywords: ['ohm', 'resistance', 'voltage'],
      answer:
          'Ohm’s law states that the current through a conductor is '
          'proportional to the potential difference across it at constant '
          'temperature: V = I R. Resistance R is measured in ohms (Ω).',
      simple:
          'Push harder (more voltage) and more current flows; make the wire '
          'harder to push through (more resistance) and less flows.',
      examples: [
        'A 12 V supply across a 4 Ω resistor drives I = 12 / 4 = 3 A.',
        'Doubling the resistance at the same voltage halves the current.',
      ],
      cards: [
        StudyCard(
          'What is Ohm’s law?',
          'V = I R — voltage equals current times resistance.',
        ),
        StudyCard('What unit is resistance measured in?', 'Ohms (Ω).'),
      ],
    ),
    _Fact(
      id: 'mitochondria',
      subject: 'Biology',
      title: 'Mitochondria',
      keywords: [
        'mitochondri',
        'atp',
        'powerhouse',
        'aerobic respiration',
        'cellular respiration',
      ],
      answer:
          'Mitochondria are the organelles where most of a cell’s ATP is made '
          'by aerobic respiration. Glucose and oxygen are used to release '
          'energy, with carbon dioxide and water as products. Their inner '
          'membrane is folded into cristae to increase surface area for the '
          'electron transport chain.',
      simple:
          'Mitochondria are the cell’s power stations: they burn glucose with '
          'oxygen to make ATP, the small energy packets the cell spends on everything.',
      examples: [
        'Muscle cells contain many mitochondria because they need a lot of ATP.',
        'Aerobic respiration: glucose + oxygen → carbon dioxide + water + energy (ATP).',
      ],
      cards: [
        StudyCard(
          'Which organelle produces most of the cell’s ATP?',
          'The mitochondrion, through aerobic respiration.',
        ),
        StudyCard(
          'Why is the inner mitochondrial membrane folded?',
          'The folds (cristae) increase surface area for the electron transport chain.',
        ),
        StudyCard(
          'What are the raw materials and products of aerobic respiration?',
          'Glucose and oxygen are used; carbon dioxide, water and ATP are produced.',
        ),
      ],
    ),
    _Fact(
      id: 'photosynthesis',
      subject: 'Biology',
      title: 'Photosynthesis',
      keywords: ['photosynth', 'chlorophyll', 'chloroplast'],
      answer:
          'Photosynthesis happens in chloroplasts. Chlorophyll absorbs light '
          'energy, which is used to convert carbon dioxide and water into '
          'glucose and oxygen: 6CO₂ + 6H₂O → C₆H₁₂O₆ + 6O₂.',
      simple:
          'Plants use sunlight to turn carbon dioxide and water into sugar for '
          'food, releasing oxygen as a by-product.',
      examples: [
        'A leaf in bright light produces more oxygen bubbles underwater than a leaf in dim light.',
        'The glucose made is used for respiration or stored as starch.',
      ],
      cards: [
        StudyCard(
          'What is the equation for photosynthesis?',
          '6CO₂ + 6H₂O → C₆H₁₂O₆ + 6O₂ (using light energy).',
        ),
        StudyCard(
          'Where does photosynthesis take place?',
          'In chloroplasts, which contain chlorophyll.',
        ),
      ],
    ),
    _Fact(
      id: 'mitosis',
      subject: 'Biology',
      title: 'Mitosis',
      keywords: ['mitosis', 'cell cycle', 'cell division'],
      answer:
          'Mitosis is cell division that produces two genetically identical '
          'daughter cells. Its stages are prophase, metaphase, anaphase and '
          'telophase, usually followed by cytokinesis. It is used for growth '
          'and repair.',
      simple:
          'A cell copies its chromosomes, lines them up, pulls the copies '
          'apart, and splits into two identical cells.',
      examples: [
        'Skin cells dividing by mitosis to heal a cut.',
        'Mnemonic for the stages: PMAT — prophase, metaphase, anaphase, telophase.',
      ],
      cards: [
        StudyCard(
          'What are the stages of mitosis in order?',
          'Prophase, metaphase, anaphase, telophase (then cytokinesis).',
        ),
        StudyCard(
          'What does mitosis produce?',
          'Two genetically identical diploid daughter cells.',
        ),
      ],
    ),
    _Fact(
      id: 'dna',
      subject: 'Biology',
      title: 'DNA',
      keywords: ['dna', 'nucleotide', 'double helix', 'gene '],
      answer:
          'DNA is a double helix made of nucleotides. Each nucleotide has a '
          'sugar, a phosphate and one of four bases: A, T, C or G. Bases pair '
          'A with T and C with G, and the sequence of bases codes for proteins.',
      simple:
          'DNA is a twisted ladder. The rungs are pairs of letters (A–T and '
          'C–G), and the order of the letters is the recipe for building proteins.',
      examples: [
        'A strand reading ATGC pairs with TACG on the opposite strand.',
        'Three bases (a codon) code for one amino acid.',
      ],
      cards: [
        StudyCard(
          'Which bases pair together in DNA?',
          'A pairs with T, and C pairs with G.',
        ),
        StudyCard(
          'What shape is DNA?',
          'A double helix of two strands of nucleotides.',
        ),
      ],
    ),
    _Fact(
      id: 'osmosis',
      subject: 'Biology',
      title: 'Osmosis and diffusion',
      keywords: [
        'osmosis',
        'diffusion',
        'cell membrane',
        'semi-permeable',
        'semipermeable',
      ],
      answer:
          'Diffusion is the net movement of particles from a region of higher '
          'concentration to lower concentration. Osmosis is the diffusion of '
          'water across a partially permeable membrane, from a dilute '
          'solution to a more concentrated one.',
      simple:
          'Particles drift from crowded places to emptier places. Osmosis is '
          'the same thing for water moving through a membrane.',
      examples: [
        'A potato chip placed in salty water shrinks as water leaves by osmosis.',
        'The smell of perfume spreading across a room is diffusion.',
      ],
      cards: [
        StudyCard(
          'What is osmosis?',
          'The diffusion of water across a partially permeable membrane from dilute to more concentrated solution.',
        ),
        StudyCard(
          'What is diffusion?',
          'The net movement of particles from higher to lower concentration.',
        ),
      ],
    ),
    _Fact(
      id: 'parts',
      subject: 'Mathematics',
      title: 'Integration by parts',
      keywords: ['integration by parts', 'by parts'],
      answer:
          'Integration by parts reverses the product rule: ∫ u dv = u v − '
          '∫ v du. Choose u as the part that gets simpler when differentiated '
          '(LIATE helps: Logarithmic, Inverse trig, Algebraic, Trig, '
          'Exponential) and dv as the part you can integrate easily.',
      simple:
          'It is a trick for integrating a product of two things: pick one '
          'part to differentiate and one to integrate, then swap using '
          '∫ u dv = u v − ∫ v du so the new integral is easier.',
      examples: [
        '∫ x eˣ dx: take u = x, dv = eˣ dx, so du = dx, v = eˣ, giving x eˣ − eˣ + C.',
        '∫ ln x dx: take u = ln x, dv = dx, giving x ln x − x + C.',
      ],
      cards: [
        StudyCard('Integration by parts formula', '∫ u dv = u v − ∫ v du'),
        StudyCard(
          'What does LIATE help you choose?',
          'Which part of the integrand to call u: Logarithmic, Inverse trig, Algebraic, Trig, Exponential.',
        ),
        StudyCard(
          'Which differentiation rule does integration by parts reverse?',
          'The product rule.',
        ),
      ],
    ),
    _Fact(
      id: 'derivative',
      subject: 'Mathematics',
      title: 'Derivatives',
      keywords: [
        'derivative',
        'differentiat',
        'gradient',
        'rate of change',
        'power rule',
        'chain rule',
      ],
      answer:
          'The derivative f′(x) is the instantaneous rate of change of f: the '
          'gradient of the tangent to the curve. Power rule: d/dx xⁿ = n xⁿ⁻¹. '
          'Chain rule: d/dx f(g(x)) = f′(g(x)) · g′(x).',
      simple:
          'A derivative tells you how steeply a curve is rising or falling at '
          'one exact point.',
      examples: [
        'd/dx (x³) = 3x², so the gradient of y = x³ at x = 2 is 12.',
        'd/dx sin(2x) = 2 cos(2x) by the chain rule.',
      ],
      cards: [
        StudyCard(
          'What does the derivative of a function represent?',
          'The instantaneous rate of change, i.e. the gradient of the tangent.',
        ),
        StudyCard('State the power rule.', 'd/dx xⁿ = n xⁿ⁻¹'),
        StudyCard('State the chain rule.', 'd/dx f(g(x)) = f′(g(x)) · g′(x)'),
      ],
    ),
    _Fact(
      id: 'integral',
      subject: 'Mathematics',
      title: 'Integration',
      keywords: ['integral', 'integrate', 'integration', 'antiderivative'],
      answer:
          'Integration is the reverse of differentiation. An indefinite '
          'integral ∫ f(x) dx gives the family of antiderivatives plus a '
          'constant C; a definite integral ∫ₐᵇ f(x) dx gives the signed area '
          'under the curve between a and b. Power rule: ∫ xⁿ dx = xⁿ⁺¹/(n+1) + C.',
      simple:
          'Integration adds up lots of tiny slices to find a total, such as the '
          'area under a curve. It undoes differentiation.',
      examples: ['∫ 3x² dx = x³ + C.', '∫₀² x dx = [x²/2] from 0 to 2 = 2.'],
      cards: [
        StudyCard(
          'What does a definite integral represent?',
          'The signed area under the curve between the limits.',
        ),
        StudyCard(
          'Power rule for integration',
          '∫ xⁿ dx = xⁿ⁺¹/(n+1) + C, for n ≠ −1.',
        ),
      ],
    ),
    _Fact(
      id: 'quadratic',
      subject: 'Mathematics',
      title: 'Quadratic equations',
      keywords: ['quadratic', 'discriminant'],
      answer:
          'For ax² + bx + c = 0 the solutions are x = (−b ± √(b² − 4ac)) / 2a. '
          'The discriminant b² − 4ac tells you the number of real roots: '
          'positive gives two, zero gives one repeated root, negative gives none.',
      simple:
          'Plug a, b and c into the quadratic formula. The number under the '
          'square root decides whether there are two, one or no real answers.',
      examples: [
        'x² − 5x + 6 = 0 has discriminant 25 − 24 = 1, so x = (5 ± 1) / 2 = 3 or 2.',
        'x² + 1 = 0 has discriminant −4, so there are no real roots.',
      ],
      cards: [
        StudyCard('Quadratic formula', 'x = (−b ± √(b² − 4ac)) / 2a'),
        StudyCard(
          'What does a negative discriminant mean?',
          'The quadratic has no real roots.',
        ),
      ],
    ),
    _Fact(
      id: 'binary-search',
      subject: 'Computer Science',
      title: 'Binary search',
      keywords: ['binary search'],
      answer:
          'Binary search finds a value in a sorted list by repeatedly '
          'comparing it with the middle element and discarding the half that '
          'cannot contain it. It runs in O(log n) time, versus O(n) for a '
          'linear scan, but it needs sorted data.',
      simple:
          'Like guessing a number from 1 to 100: always guess the middle and '
          'ask “higher or lower?”. Each guess throws away half the options.',
      examples: [
        'Searching 1,000 sorted items takes at most about 10 comparisons (2¹⁰ = 1024).',
        'Looking up a name in a phone book by opening near the middle and narrowing down.',
      ],
      cards: [
        StudyCard('What is the time complexity of binary search?', 'O(log n).'),
        StudyCard(
          'What does binary search require?',
          'The data must be sorted.',
        ),
        StudyCard(
          'How does binary search work?',
          'Compare with the middle element and discard the half that cannot contain the target, repeating until found.',
        ),
      ],
    ),
    _Fact(
      id: 'recursion',
      subject: 'Computer Science',
      title: 'Recursion',
      keywords: ['recursion', 'recursive'],
      answer:
          'Recursion is when a function solves a problem by calling itself on '
          'a smaller version of the same problem. Every recursive function '
          'needs a base case that stops the calls and a recursive case that '
          'moves towards it, for example factorial(n) = n × factorial(n − 1) '
          'with factorial(0) = 1.',
      simple:
          'A function that hands a smaller copy of the job to itself until the '
          'job is so small the answer is obvious.',
      examples: [
        'factorial(4) = 4 × factorial(3) = 4 × 3 × 2 × 1 = 24.',
        'Fibonacci: fib(n) = fib(n − 1) + fib(n − 2) with fib(0) = 0 and fib(1) = 1.',
      ],
      cards: [
        StudyCard(
          'What two parts does every recursive function need?',
          'A base case that stops the recursion and a recursive case that moves towards it.',
        ),
        StudyCard(
          'Define recursion.',
          'A function solving a problem by calling itself on a smaller instance of the same problem.',
        ),
      ],
    ),
    _Fact(
      id: 'big-o',
      subject: 'Computer Science',
      title: 'Time complexity',
      keywords: ['big o', 'big-o', 'time complexity', 'complexity'],
      answer:
          'Big-O notation describes how an algorithm’s running time grows with '
          'input size n, ignoring constants. Common classes from fastest to '
          'slowest are O(1), O(log n), O(n), O(n log n), O(n²) and O(2ⁿ).',
      simple:
          'Big-O tells you how badly an algorithm slows down as the input gets '
          'bigger, not how fast it is on a single small input.',
      examples: [
        'Reading one array element is O(1); scanning the whole array is O(n).',
        'Two nested loops over n items are O(n²).',
      ],
      cards: [
        StudyCard(
          'What does Big-O notation describe?',
          'How an algorithm’s running time or space grows as the input size grows.',
        ),
        StudyCard(
          'Order these from fastest to slowest: O(n²), O(1), O(n), O(log n)',
          'O(1), O(log n), O(n), O(n²).',
        ),
      ],
    ),
    _Fact(
      id: 'pythagoras',
      subject: 'Mathematics',
      title: 'Pythagoras’ theorem',
      keywords: ['pythagor', 'hypotenuse'],
      answer:
          'In a right-angled triangle the square of the hypotenuse equals the '
          'sum of the squares of the other two sides: a² + b² = c².',
      simple:
          'For a right triangle, square the two short sides and add them to get '
          'the square of the long side.',
      examples: [
        'Sides 3 and 4 give c² = 9 + 16 = 25, so the hypotenuse is 5.',
        'A 5 m ladder against a wall with its foot 3 m away reaches 4 m up.',
      ],
      cards: [
        StudyCard(
          'State Pythagoras’ theorem.',
          'In a right-angled triangle, a² + b² = c², where c is the hypotenuse.',
        ),
      ],
    ),
  ];
}

/// Small shared formatting helpers for the student screens.
class StudyFormat {
  StudyFormat._();

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  /// "Today", "Yesterday", "3 days ago", "2 weeks ago", else "12 Mar".
  static String relativeDay(DateTime date, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final a = DateTime(date.year, date.month, date.day);
    final b = DateTime(n.year, n.month, n.day);
    final days = b.difference(a).inDays;
    if (days <= 0) return 'Today';
    if (days == 1) return 'Yesterday';
    if (days < 7) return '$days days ago';
    if (days < 30) {
      final w = (days / 7).floor();
      return w == 1 ? '1 week ago' : '$w weeks ago';
    }
    return '${date.day} ${_months[date.month - 1]}';
  }

  /// "Just now", "5 min ago", "2 h ago", then [relativeDay].
  static String relativeTime(DateTime time, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final d = n.difference(time);
    if (d.inMinutes < 1) return 'Just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24 && n.day == time.day) return '${d.inHours} h ago';
    return relativeDay(time, now: n);
  }

  static String plural(int n, String one, [String? many]) =>
      '$n ${n == 1 ? one : (many ?? '${one}s')}';
}
