import '../../../models/models.dart';

/// One graded paper of a student in one of the class's exams.
class RosterResult {
  final Exam exam;
  final int percent;

  /// Sat in the app (graded by the server) rather than scanned from paper.
  final bool online;
  final DateTime date;

  const RosterResult({
    required this.exam,
    required this.percent,
    required this.online,
    required this.date,
  });
}

/// A student of a class with the marks they really have.
class RosterEntry {
  /// Stable id for keys: the account id when they joined, else the roster id.
  final String id;
  final String name;

  /// Set when the student joined with the class code (server accounts).
  final ClassMember? member;

  /// Graded papers, newest first.
  final List<RosterResult> results;

  const RosterEntry({
    required this.id,
    required this.name,
    this.member,
    this.results = const [],
  });

  bool get graded => results.isNotEmpty;

  /// Mean of [results], or null when nothing has been graded yet.
  int? get average => results.isEmpty
      ? null
      : (results.fold<int>(0, (s, r) => s + r.percent) / results.length)
            .round();
}

/// Builds a class roster from real data only: students who joined with the
/// code, names the teacher added, and the papers graded in the class's exams.
abstract final class ClassRoster {
  static String _key(String name) =>
      name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static int _percent(Submission s, Exam e) {
    final marks = e.totalMarks;
    return marks == 0 ? 0 : (s.score(e.questions) * 100 / marks).round();
  }

  /// Joined [members] first, then roster names that are not already a member.
  /// Papers match by account id (sat in the app) or by name (scanned).
  static List<RosterEntry> build(
    ClassRoom c,
    Iterable<Exam> exams, {
    List<ClassMember>? members,
  }) {
    final ids = <String>[];
    final names = <String, String>{};
    final rows = <String, (String, ClassMember?)>{};
    for (final m in members ?? const <ClassMember>[]) {
      if (rows.containsKey(m.id)) continue;
      ids.add(m.id);
      rows[m.id] = (m.name, m);
      names.putIfAbsent(_key(m.name), () => m.id);
    }
    for (final s in c.students) {
      final k = _key(s.name);
      if (k.isEmpty || names.containsKey(k)) continue;
      ids.add(s.id);
      rows[s.id] = (s.name, null);
      names[k] = s.id;
    }

    final results = <String, List<RosterResult>>{};
    for (final e in exams) {
      if (e.classId != c.id) continue;
      for (final s in e.submissions) {
        final id = s.studentId != null && rows.containsKey(s.studentId)
            ? s.studentId!
            : names[_key(s.studentName)];
        if (id == null) continue;
        results
            .putIfAbsent(id, () => [])
            .add(
              RosterResult(
                exam: e,
                percent: _percent(s, e),
                online: s.online,
                date: s.submittedAt ?? e.createdAt,
              ),
            );
      }
    }

    return [
      for (final id in ids)
        RosterEntry(
          id: id,
          name: rows[id]!.$1,
          member: rows[id]!.$2,
          results: (results[id] ?? [])
            ..sort((a, b) => b.date.compareTo(a.date)),
        ),
    ];
  }

  /// Mean of every graded paper in [exams] (optionally only [classId]'s);
  /// null when none has been graded.
  static int? paperAverage(Iterable<Exam> exams, {String? classId}) {
    var sum = 0;
    var n = 0;
    for (final e in exams) {
      if (classId != null && e.classId != classId) continue;
      for (final s in e.submissions) {
        sum += _percent(s, e);
        n++;
      }
    }
    return n == 0 ? null : (sum / n).round();
  }
}
