import '../../../models/models.dart';

/// Marks a student earned on an assigned test, as graded by the server.
class AssignmentResult {
  final int score;
  final int total;
  final int durationSeconds;
  final DateTime submittedAt;

  /// The answer key is released after the due date (at once when there is none).
  final bool revealed;

  const AssignmentResult({
    required this.score,
    required this.total,
    required this.durationSeconds,
    required this.submittedAt,
    required this.revealed,
  });

  int get percent => total == 0 ? 0 : (score * 100 / total).round();

  AssignmentResult copyWith({bool? revealed}) => AssignmentResult(
    score: score,
    total: total,
    durationSeconds: durationSeconds,
    submittedAt: submittedAt,
    revealed: revealed ?? this.revealed,
  );
}

/// A test a teacher handed to one of the student's classes.
class Assignment {
  /// `<teacherId>:<examId>`; the key every assignment endpoint uses.
  final String ref;
  final String title;
  final String subject;
  final String className;
  final String teacherName;
  final int durationMinutes;
  final int questionCount;
  final int totalMarks;
  final DateTime? dueAt;

  /// Past the due date (plus a short grace period): no new submissions.
  final bool closed;
  final AssignmentResult? result;

  const Assignment({
    required this.ref,
    required this.title,
    required this.subject,
    required this.className,
    required this.teacherName,
    required this.durationMinutes,
    required this.questionCount,
    required this.totalMarks,
    this.dueAt,
    this.closed = false,
    this.result,
  });

  bool get submitted => result != null;

  /// Still open for this student.
  bool get pending => !submitted && !closed;

  /// Due within the next day.
  bool dueSoon(DateTime now) =>
      pending && dueAt != null && dueAt!.difference(now) < const Duration(days: 1);

  Assignment copyWith({AssignmentResult? result, bool? closed}) => Assignment(
    ref: ref,
    title: title,
    subject: subject,
    className: className,
    teacherName: teacherName,
    durationMinutes: durationMinutes,
    questionCount: questionCount,
    totalMarks: totalMarks,
    dueAt: dueAt,
    closed: closed ?? this.closed,
    result: result ?? this.result,
  );
}

/// The questions of an assignment. [McqQuestion.correct] is only meaningful
/// when [hasKey]: the server keeps the key back until it may be shown.
class AssignmentPaper {
  final Assignment assignment;
  final List<McqQuestion> questions;
  final bool hasKey;

  /// The student's own answers once they have submitted.
  final List<int?>? answers;

  const AssignmentPaper({
    required this.assignment,
    required this.questions,
    required this.hasKey,
    this.answers,
  });
}

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

AssignmentResult? _result(Object? raw) {
  if (raw is! Map) return null;
  return AssignmentResult(
    score: raw['score'] as int? ?? 0,
    total: raw['total'] as int? ?? 0,
    durationSeconds: raw['durationSeconds'] as int? ?? 0,
    submittedAt: _date(raw['submittedAt']) ?? DateTime.now(),
    revealed: raw['revealed'] as bool? ?? false,
  );
}

Assignment assignmentFromApi(Map<String, Object?> j) => Assignment(
  ref: j['ref']! as String,
  title: j['title'] as String? ?? '',
  subject: j['subject'] as String? ?? '',
  className: j['className'] as String? ?? '',
  teacherName: j['teacherName'] as String? ?? '',
  durationMinutes: j['durationMinutes'] as int? ?? 0,
  questionCount: j['questionCount'] as int? ?? 0,
  totalMarks: j['totalMarks'] as int? ?? 0,
  dueAt: _date(j['dueAt']),
  closed: j['closed'] as bool? ?? false,
  result: _result(j['submission']),
);

AssignmentPaper assignmentPaperFromApi(Map<String, Object?> j) {
  final a = assignmentFromApi(j);
  final raw = (j['questions'] as List? ?? const []).cast<Map>();
  final hasKey = raw.isNotEmpty && raw.every((q) => q['correct'] is int);
  final subject = a.subject;
  return AssignmentPaper(
    assignment: a,
    hasKey: hasKey,
    questions: [
      for (final q in raw)
        McqQuestion(
          id: q['id'] as String? ?? '',
          subject: subject,
          topic: q['topic'] as String? ?? '',
          text: q['text'] as String? ?? '',
          options: [for (final o in (q['options'] as List? ?? const [])) '$o'],
          correct: q['correct'] as int? ?? 0,
          explanation: '',
        ),
    ],
    answers: j['answers'] is List
        ? [for (final a in j['answers'] as List) a as int?]
        : null,
  );
}

/// Parses the result the server returns right after a submission.
AssignmentResult submissionResultFromApi(Map<String, Object?> j) =>
    _result(j)!;

/// Online results as the teacher's [Submission]s, grouped by exam id.
Map<String, List<Submission>> onlineSubmissionsFromApi(Object? raw) {
  final out = <String, List<Submission>>{};
  for (final e in (raw as List? ?? const [])) {
    if (e is! Map) continue;
    final examId = e['examId'];
    final studentId = e['studentId'];
    if (examId is! String || studentId is! String) continue;
    out.putIfAbsent(examId, () => []).add(
      Submission(
        id: 'online-$studentId',
        studentName: e['studentName'] as String? ?? 'Student',
        answers: [for (final a in (e['answers'] as List? ?? const [])) a as int?],
        online: true,
        studentId: studentId,
        submittedAt: _date(e['submittedAt']),
      ),
    );
  }
  return out;
}
