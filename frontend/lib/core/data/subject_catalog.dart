import 'question_bank.dart';

/// Rules and suggestions for the subjects a student studies.
///
/// A subject is just a name. The offline question bank covers a few of them
/// ([hasBank]); every other subject is studied from the student's own material.
class SubjectCatalog {
  SubjectCatalog._();

  /// Most subjects one account can keep (the server enforces the same cap).
  static const int maxSubjects = 30;

  /// Longest subject name.
  static const int maxLength = 40;

  /// Chip labels that already mean something else in the app.
  static const _reserved = {'mixed', 'all', 'other'};

  /// Offered when adding a subject; the first four have offline questions.
  static const List<String> suggestions = [
    'Physics',
    'Mathematics',
    'Biology',
    'Computer Science',
    'Chemistry',
    'Economics',
    'History',
    'Literature',
    'Geography',
    'English',
    'Psychology',
    'Statistics',
    'Business Studies',
    'Accounting',
    'Political Science',
    'Philosophy',
    'Law',
    'Art & Design',
  ];

  /// Trims and collapses inner whitespace; "  data   science " → "data science".
  static String clean(String raw) => raw.trim().replaceAll(RegExp(r'\s+'), ' ');

  static String _key(String s) => clean(s).toLowerCase();

  /// The name to store for [raw]: a known subject keeps its proper spelling
  /// ("physics" → "Physics"), anything else is kept as typed.
  static String canonical(String raw) {
    final c = clean(raw);
    final k = c.toLowerCase();
    for (final s in suggestions) {
      if (s.toLowerCase() == k) return s;
    }
    return c;
  }

  /// Why [raw] cannot be added next to [existing] (null when it can). Pass
  /// [except] when renaming so a subject does not clash with itself.
  static String? validate(
    String raw,
    Iterable<String> existing, {
    String? except,
  }) {
    final c = clean(raw);
    if (c.isEmpty) return 'Enter a subject name.';
    if (c.length > maxLength) {
      return 'Keep it under $maxLength characters.';
    }
    if (RegExp(r'[\u0000-\u001f\u007f]').hasMatch(c)) {
      return 'That name has characters we can’t use.';
    }
    if (_reserved.contains(c.toLowerCase())) {
      return '“$c” is used for something else here. Try a more specific name.';
    }
    final k = c.toLowerCase();
    for (final s in existing) {
      if (except != null && _key(s) == _key(except)) continue;
      if (_key(s) == k) return 'You already have “$s”.';
    }
    return null;
  }

  /// Whether the offline bank has questions for [subject].
  static bool hasBank(String subject) {
    final k = _key(subject);
    return QuestionBank.subjects.any((s) => s.toLowerCase() == k);
  }

  /// Suggestions not yet in [mine], in display order.
  static List<String> remainingSuggestions(Iterable<String> mine) {
    final have = {for (final s in mine) _key(s)};
    return [
      for (final s in suggestions)
        if (!have.contains(_key(s))) s,
    ];
  }

  /// [a] and [b] name the same subject (case and spacing aside).
  static bool same(String a, String b) => _key(a) == _key(b);
}
