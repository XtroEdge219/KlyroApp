import 'question_models.dart';

/// Finds questions that ask the same thing in (nearly) the same words, so a
/// paper or bank does not end up with the same question twice. Plain text
/// similarity, no network: works offline and on every save.
class DuplicateDetector {
  DuplicateDetector._();

  /// Similarity at or above this counts as a duplicate.
  static const threshold = 0.78;

  static const _stop = {
    'a', 'an', 'the', 'of', 'to', 'in', 'on', 'for', 'and', 'or', 'is', 'are',
    'was', 'were', 'be', 'by', 'with', 'what', 'which', 'who', 'how', 'why',
    'when', 'where', 'does', 'do', 'did', 'its', 'it', 'this', 'that', 'as',
    'at', 'from', 'following', 'give', 'state', 'write', 'briefly', 'explain',
    'describe', 'define',
  };

  /// Lower case, punctuation removed, single spaces.
  static String normalize(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  /// 0 (nothing in common) … 1 (same question). Uses the overlap of the
  /// meaningful words, so "What is osmosis?" and "Define osmosis." match.
  static double similarity(String a, String b) =>
      _Sig.of(a).similarity(_Sig.of(b));

  static bool same(QuestionItem a, QuestionItem b) =>
      a.type == b.type && similarity(a.text, b.text) >= threshold;

  /// The existing question [q] duplicates, if any.
  static QuestionItem? findIn(QuestionItem q, Iterable<QuestionItem> pool) {
    final sig = _Sig.of(q.text);
    for (final other in pool) {
      if (other.id == q.id || other.type != q.type) continue;
      if (sig.similarity(_Sig.of(other.text)) >= threshold) return other;
    }
    return null;
  }

  /// Groups of duplicates within [items] (each group in original order, the
  /// first entry being the one to keep).
  static List<List<QuestionItem>> groups(List<QuestionItem> items) {
    final sigs = [for (final q in items) _Sig.of(q.text)];
    final taken = <int>{};
    final out = <List<QuestionItem>>[];
    for (var i = 0; i < items.length; i++) {
      if (taken.contains(i)) continue;
      final group = [items[i]];
      for (var j = i + 1; j < items.length; j++) {
        if (taken.contains(j) || items[j].type != items[i].type) continue;
        if (sigs[i].similarity(sigs[j]) >= threshold) {
          group.add(items[j]);
          taken.add(j);
        }
      }
      if (group.length > 1) out.add(group);
    }
    return out;
  }

  /// [items] without the later copies of any duplicate (also of anything in
  /// [existing]).
  static List<QuestionItem> dedupe(
    List<QuestionItem> items, {
    Iterable<QuestionItem> existing = const [],
  }) {
    final kept = <(QuestionItem, _Sig)>[
      for (final q in existing) (q, _Sig.of(q.text)),
    ];
    final out = <QuestionItem>[];
    for (final q in items) {
      final sig = _Sig.of(q.text);
      final dup = kept.any(
        (k) => k.$1.type == q.type && k.$2.similarity(sig) >= threshold,
      );
      if (dup) continue;
      kept.add((q, sig));
      out.add(q);
    }
    return out;
  }
}

/// A question reduced to what matters for comparing it.
class _Sig {
  final String norm;
  final Set<String> words;
  const _Sig(this.norm, this.words);

  factory _Sig.of(String text) {
    final norm = DuplicateDetector.normalize(text);
    return _Sig(norm, {
      for (final w in norm.split(' '))
        if (w.isNotEmpty && !DuplicateDetector._stop.contains(w)) w,
    });
  }

  double similarity(_Sig o) {
    if (norm.isEmpty || o.norm.isEmpty) return 0;
    if (norm == o.norm) return 1;
    if (words.isEmpty || o.words.isEmpty) return 0;
    final common = words.intersection(o.words).length;
    final small = words.length < o.words.length ? words.length : o.words.length;
    final large = words.length < o.words.length ? o.words.length : words.length;
    final jaccard = common / (words.length + o.words.length - common);
    // Very short questions need near-total overlap, and a tiny question inside
    // a long one is not a duplicate.
    if (small <= 2) return common == small && large <= 3 ? 1 : jaccard;
    if (large > small * 2) return jaccard;
    // Overlap relative to the shorter question: a reworded question that adds
    // a few words is still the same question.
    return (common / small + jaccard) / 2;
  }
}
