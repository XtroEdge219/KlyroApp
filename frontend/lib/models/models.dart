/// Plain data models shared by every screen. Everything is in-memory.
library;

enum UserRole { student, teacher }

enum DocKind { pdf, image, note, link }

/// Where an AI chat answer came from (drives the source badge).
enum AnswerSource { notes, general, notFound }

class UserProfile {
  final String name;
  final String email;
  final UserRole role;

  /// Student: grade / programme. Teacher: department.
  final String affiliation;
  final String institution;
  final List<String> subjects;
  final String studyGoal;

  /// Minutes the student wants to study each day; 0 = not chosen yet.
  final int dailyGoalMinutes;

  /// False for accounts created with Google, until the owner adds a password.
  final bool hasPassword;

  const UserProfile({
    required this.name,
    required this.email,
    required this.role,
    this.affiliation = '',
    this.institution = '',
    this.subjects = const [],
    this.studyGoal = '',
    this.dailyGoalMinutes = 0,
    this.hasPassword = true,
  });

  UserProfile copyWith({
    String? name,
    String? email,
    UserRole? role,
    String? affiliation,
    String? institution,
    List<String>? subjects,
    String? studyGoal,
    int? dailyGoalMinutes,
  }) => UserProfile(
    name: name ?? this.name,
    email: email ?? this.email,
    role: role ?? this.role,
    affiliation: affiliation ?? this.affiliation,
    institution: institution ?? this.institution,
    subjects: subjects ?? this.subjects,
    studyGoal: studyGoal ?? this.studyGoal,
    dailyGoalMinutes: dailyGoalMinutes ?? this.dailyGoalMinutes,
    hasPassword: hasPassword,
  );

  String get initials {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }

  String get firstName {
    final parts = name.trim().split(RegExp(r'\s+'));
    // Skip honorifics such as "Prof." / "Dr."
    final real = parts.where((p) => !p.endsWith('.')).toList();
    return real.isEmpty ? name : real.first;
  }
}

/// How the app picks its light or dark look.
enum AppearanceMode { system, light, dark }

class AppSettings {
  final AppearanceMode appearance;
  final bool pushNotifications;
  final bool studyReminders;
  final bool groundedAnswersOnly;
  final bool haptics;
  final bool offlineNotes;
  final bool cameraPermission;
  final bool micPermission;
  final bool notificationPermission;

  /// When the daily study reminder fires, in minutes after midnight (local).
  final int reminderMinutes;

  const AppSettings({
    this.appearance = AppearanceMode.system,
    this.pushNotifications = true,
    this.studyReminders = true,
    this.groundedAnswersOnly = true,
    this.haptics = true,
    this.offlineNotes = false,
    this.cameraPermission = false,
    this.micPermission = false,
    this.notificationPermission = false,
    this.reminderMinutes = 19 * 60,
  });

  AppSettings copyWith({
    AppearanceMode? appearance,
    bool? pushNotifications,
    bool? studyReminders,
    bool? groundedAnswersOnly,
    bool? haptics,
    bool? offlineNotes,
    bool? cameraPermission,
    bool? micPermission,
    bool? notificationPermission,
    int? reminderMinutes,
  }) => AppSettings(
    appearance: appearance ?? this.appearance,
    pushNotifications: pushNotifications ?? this.pushNotifications,
    studyReminders: studyReminders ?? this.studyReminders,
    groundedAnswersOnly: groundedAnswersOnly ?? this.groundedAnswersOnly,
    haptics: haptics ?? this.haptics,
    offlineNotes: offlineNotes ?? this.offlineNotes,
    cameraPermission: cameraPermission ?? this.cameraPermission,
    micPermission: micPermission ?? this.micPermission,
    notificationPermission:
        notificationPermission ?? this.notificationPermission,
    reminderMinutes: reminderMinutes ?? this.reminderMinutes,
  );
}

class AppNotification {
  final String id;
  final String title;
  final String body;
  final DateTime time;
  final bool read;

  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.time,
    this.read = false,
  });

  AppNotification markRead() =>
      AppNotification(id: id, title: title, body: body, time: time, read: true);
}

// ───────────────────────── Student ─────────────────────────

class LibraryDoc {
  final String id;
  final String title;
  final String subject;
  final int pages;
  final DocKind kind;
  final DateTime addedAt;
  final String summary;
  final List<String> topics;

  /// Extracted text of the material (capped); what the study chat answers from.
  final String content;

  const LibraryDoc({
    required this.id,
    required this.title,
    required this.subject,
    required this.pages,
    required this.kind,
    required this.addedAt,
    this.summary = '',
    this.topics = const [],
    this.content = '',
  });

  LibraryDoc copyWith({String? title, String? subject}) => LibraryDoc(
    id: id,
    title: title ?? this.title,
    subject: subject ?? this.subject,
    pages: pages,
    kind: kind,
    addedAt: addedAt,
    summary: summary,
    topics: topics,
    content: content,
  );
}

class ChatMessage {
  final String id;
  final bool fromUser;
  final String text;
  final AnswerSource? source;

  /// Citation labels, e.g. "Ch. 4 · p. 112".
  final List<String> citations;
  final DateTime time;

  const ChatMessage({
    required this.id,
    required this.fromUser,
    required this.text,
    this.source,
    this.citations = const [],
    required this.time,
  });
}

class Flashcard {
  final String id;
  final String front;
  final String back;
  final String source;
  final bool mastered;

  /// Spaced-repetition schedule (see `Srs`). A card that has never been
  /// reviewed has no `dueAt` and is due straight away.
  final DateTime? dueAt;
  final int intervalDays;
  final int easeX100;
  final int reps;
  final int lapses;

  const Flashcard({
    required this.id,
    required this.front,
    required this.back,
    this.source = '',
    this.mastered = false,
    this.dueAt,
    this.intervalDays = 0,
    this.easeX100 = 250,
    this.reps = 0,
    this.lapses = 0,
  });

  /// Cards saved before scheduling existed keep their old meaning: mastered
  /// ones are not due, the rest are.
  bool isDue(DateTime now) =>
      dueAt != null ? !dueAt!.isAfter(now) : !mastered;

  Flashcard copyWith({
    bool? mastered,
    DateTime? dueAt,
    int? intervalDays,
    int? easeX100,
    int? reps,
    int? lapses,
  }) => Flashcard(
    id: id,
    front: front,
    back: back,
    source: source,
    mastered: mastered ?? this.mastered,
    dueAt: dueAt ?? this.dueAt,
    intervalDays: intervalDays ?? this.intervalDays,
    easeX100: easeX100 ?? this.easeX100,
    reps: reps ?? this.reps,
    lapses: lapses ?? this.lapses,
  );
}

class McqQuestion {
  final String id;
  final String subject;
  final String topic;
  final String text;
  final List<String> options;
  final int correct;
  final String explanation;

  /// 1 = easy, 2 = medium, 3 = hard.
  final int difficulty;

  const McqQuestion({
    required this.id,
    required this.subject,
    required this.topic,
    required this.text,
    required this.options,
    required this.correct,
    required this.explanation,
    this.difficulty = 2,
  });

  McqQuestion withSubject(String subject) => McqQuestion(
    id: id,
    subject: subject,
    topic: topic,
    text: text,
    options: options,
    correct: correct,
    explanation: explanation,
    difficulty: difficulty,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'subject': subject,
    'topic': topic,
    'text': text,
    'options': options,
    'correct': correct,
    'explanation': explanation,
    'difficulty': difficulty,
  };

  factory McqQuestion.fromJson(Map<String, Object?> json) => McqQuestion(
    id: json['id']! as String,
    subject: json['subject'] as String? ?? '',
    topic: json['topic'] as String? ?? '',
    text: json['text']! as String,
    options: [for (final o in json['options']! as List) o as String],
    correct: json['correct']! as int,
    explanation: json['explanation'] as String? ?? '',
    difficulty: json['difficulty'] as int? ?? 2,
  );
}

enum AttemptKind { practice, test }

class QuizAttempt {
  final String id;
  final String title;
  final AttemptKind kind;
  final DateTime date;
  final List<McqQuestion> questions;

  /// Chosen option index per question, null = skipped.
  final List<int?> answers;
  final int durationSeconds;

  /// Wrong answers cost [penaltyPerWrong] of a mark (skipped ones cost nothing).
  final bool negativeMarking;

  /// The test was set up to keep explanations out of the results.
  final bool hideExplanations;

  static const double penaltyPerWrong = 0.25;

  const QuizAttempt({
    required this.id,
    required this.title,
    required this.kind,
    required this.date,
    required this.questions,
    required this.answers,
    this.durationSeconds = 0,
    this.negativeMarking = false,
    this.hideExplanations = false,
  });

  int get total => questions.length;

  int get wrongCount {
    var n = 0;
    for (var i = 0; i < questions.length; i++) {
      final a = answers[i];
      if (a != null && a != questions[i].correct) n++;
    }
    return n;
  }

  /// Marks earned: one per correct answer, minus the penalty when it applies.
  double get score =>
      correctCount - (negativeMarking ? wrongCount * penaltyPerWrong : 0);

  int get correctCount {
    var n = 0;
    for (var i = 0; i < questions.length; i++) {
      if (answers[i] == questions[i].correct) n++;
    }
    return n;
  }

  int get percent =>
      total == 0 ? 0 : (score.clamp(0, total) * 100 / total).round();
}

/// A quiz generated from an uploaded file and saved by the student. Keeps the
/// (truncated) source text so it can be regenerated without re-uploading.
class SavedQuiz {
  final String id;
  final String title;
  final DateTime createdAt;

  /// 1 = easy, 2 = medium, 3 = hard.
  final int difficulty;
  final List<String> sourceNames;
  final List<McqQuestion> questions;
  final String sourceText;

  /// Chosen option per question from the latest attempt (null = unanswered).
  /// Null when the quiz has never been taken.
  final List<int?>? lastAnswers;
  final int attempts;
  final int bestPercent;

  const SavedQuiz({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.difficulty,
    required this.sourceNames,
    required this.questions,
    this.sourceText = '',
    this.lastAnswers,
    this.attempts = 0,
    this.bestPercent = 0,
  });

  int? get lastPercent {
    final a = lastAnswers;
    if (a == null || questions.isEmpty) return null;
    var n = 0;
    for (var i = 0; i < questions.length; i++) {
      if (a[i] == questions[i].correct) n++;
    }
    return (n * 100 / questions.length).round();
  }

  /// A copy whose questions about subject [from] are filed under [to].
  SavedQuiz withSubjectRenamed(String from, String to) {
    final f = from.trim().toLowerCase();
    return SavedQuiz(
      id: id,
      title: title,
      createdAt: createdAt,
      difficulty: difficulty,
      sourceNames: sourceNames,
      questions: [
        for (final q in questions)
          q.subject.trim().toLowerCase() == f ? q.withSubject(to) : q,
      ],
      sourceText: sourceText,
      lastAnswers: lastAnswers,
      attempts: attempts,
      bestPercent: bestPercent,
    );
  }

  SavedQuiz withAttempt(List<int?> answers) {
    var n = 0;
    for (var i = 0; i < questions.length; i++) {
      if (answers[i] == questions[i].correct) n++;
    }
    final pct = questions.isEmpty ? 0 : (n * 100 / questions.length).round();
    return SavedQuiz(
      id: id,
      title: title,
      createdAt: createdAt,
      difficulty: difficulty,
      sourceNames: sourceNames,
      questions: questions,
      sourceText: sourceText,
      lastAnswers: List<int?>.of(answers),
      attempts: attempts + 1,
      bestPercent: pct > bestPercent ? pct : bestPercent,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'createdAt': createdAt.toIso8601String(),
    'difficulty': difficulty,
    'sourceNames': sourceNames,
    'questions': [for (final q in questions) q.toJson()],
    'sourceText': sourceText,
    'lastAnswers': lastAnswers,
    'attempts': attempts,
    'bestPercent': bestPercent,
  };

  factory SavedQuiz.fromJson(Map<String, Object?> json) {
    final answers = json['lastAnswers'] as List?;
    return SavedQuiz(
      id: json['id']! as String,
      title: json['title']! as String,
      createdAt: DateTime.parse(json['createdAt']! as String),
      difficulty: json['difficulty'] as int? ?? 2,
      sourceNames: [
        for (final s in json['sourceNames'] as List? ?? const []) s as String,
      ],
      questions: [
        for (final q in json['questions']! as List)
          McqQuestion.fromJson((q as Map).cast<String, Object?>()),
      ],
      sourceText: json['sourceText'] as String? ?? '',
      lastAnswers: answers == null
          ? null
          : [for (final a in answers) a as int?],
      attempts: json['attempts'] as int? ?? 0,
      bestPercent: json['bestPercent'] as int? ?? 0,
    );
  }
}

// ───────────────────────── Teacher ─────────────────────────

class ClassStudent {
  final String id;
  final String name;

  /// Average grade 0–100.
  final int average;
  final int attendance;

  const ClassStudent({
    required this.id,
    required this.name,
    required this.average,
    this.attendance = 95,
  });
}

class ClassRoom {
  final String id;
  final String name;
  final String subject;
  final String section;
  final String room;
  final String schedule;
  final List<ClassStudent> students;

  /// Code students enter to join this class. Issued by the server, so it is
  /// empty until the class has been saved (and always empty offline).
  final String joinCode;

  const ClassRoom({
    required this.id,
    required this.name,
    required this.subject,
    required this.section,
    required this.room,
    required this.schedule,
    this.students = const [],
    this.joinCode = '',
  });

  ClassRoom copyWith({List<ClassStudent>? students, String? joinCode}) =>
      ClassRoom(
        id: id,
        name: name,
        subject: subject,
        section: section,
        room: room,
        schedule: schedule,
        students: students ?? this.students,
        joinCode: joinCode ?? this.joinCode,
      );

  int get average => students.isEmpty
      ? 0
      : (students.fold<int>(0, (s, e) => s + e.average) / students.length)
            .round();
}

/// A class a student has joined with its code.
class Enrollment {
  final String code;
  final String name;
  final String subject;
  final String section;
  final String room;
  final String schedule;
  final String teacherName;
  final DateTime joinedAt;

  const Enrollment({
    required this.code,
    required this.name,
    required this.subject,
    required this.section,
    required this.room,
    required this.schedule,
    required this.teacherName,
    required this.joinedAt,
  });
}

/// A student account enrolled in one of the teacher's classes.
class ClassMember {
  final String id;
  final String name;
  final String email;
  final DateTime joinedAt;

  /// Version of their profile picture; null when they have none.
  final DateTime? avatarUpdatedAt;

  const ClassMember({
    required this.id,
    required this.name,
    required this.email,
    required this.joinedAt,
    this.avatarUpdatedAt,
  });
}

/// A device that is signed in to the account.
class DeviceSession {
  final String id;
  final String device;
  final DateTime createdAt;
  final DateTime lastUsedAt;
  final bool current;

  const DeviceSession({
    required this.id,
    required this.device,
    required this.createdAt,
    required this.lastUsedAt,
    required this.current,
  });
}

class LessonSection {
  final String title;
  final int minutes;
  final String body;

  const LessonSection({
    required this.title,
    required this.minutes,
    required this.body,
  });
}

class LessonPlan {
  final String id;
  final String title;
  final String subject;
  final String grade;
  final int durationMinutes;
  final List<String> objectives;
  final List<LessonSection> sections;
  final DateTime createdAt;
  final String? classId;

  const LessonPlan({
    required this.id,
    required this.title,
    required this.subject,
    required this.grade,
    required this.durationMinutes,
    required this.objectives,
    required this.sections,
    required this.createdAt,
    this.classId,
  });
}

class ExamQuestion {
  final String id;
  final String topic;
  final String text;
  final List<String> options;
  final int correct;
  final int marks;

  const ExamQuestion({
    required this.id,
    required this.topic,
    required this.text,
    required this.options,
    required this.correct,
    this.marks = 1,
  });

  ExamQuestion copyWith({
    String? text,
    List<String>? options,
    int? correct,
    int? marks,
    String? topic,
  }) => ExamQuestion(
    id: id,
    topic: topic ?? this.topic,
    text: text ?? this.text,
    options: options ?? this.options,
    correct: correct ?? this.correct,
    marks: marks ?? this.marks,
  );
}

enum ExamStatus { draft, ready, grading, published }

class Submission {
  final String id;
  final String studentName;

  /// Marked option per question (null = blank). Questions are in Set A order.
  final List<int?> answers;

  /// Teacher override per question: true = force correct, false = force wrong.
  final Map<int, bool> overrides;

  /// Question indexes the scanner was unsure about (smudged / double mark).
  final Set<int> flagged;
  final bool reviewed;

  /// Sat in the app by an enrolled student (graded by the server) rather than
  /// scanned from paper. These are read-only copies, never written back with
  /// the exam.
  final bool online;
  final String? studentId;
  final DateTime? submittedAt;

  const Submission({
    required this.id,
    required this.studentName,
    required this.answers,
    this.overrides = const {},
    this.flagged = const {},
    this.reviewed = false,
    this.online = false,
    this.studentId,
    this.submittedAt,
  });

  Submission copyWith({
    Map<int, bool>? overrides,
    Set<int>? flagged,
    bool? reviewed,
  }) => Submission(
    id: id,
    studentName: studentName,
    answers: answers,
    overrides: overrides ?? this.overrides,
    flagged: flagged ?? this.flagged,
    reviewed: reviewed ?? this.reviewed,
    online: online,
    studentId: studentId,
    submittedAt: submittedAt,
  );

  bool isCorrect(int index, ExamQuestion q) =>
      overrides[index] ??
      (index < answers.length && answers[index] == q.correct);

  int score(List<ExamQuestion> qs) {
    var s = 0;
    for (var i = 0; i < qs.length; i++) {
      if (isCorrect(i, qs[i])) s += qs[i].marks;
    }
    return s;
  }

  bool get needsReview => flagged.isNotEmpty && !reviewed;
}

class Exam {
  final String id;
  final String title;
  final String classId;
  final String subject;
  final List<ExamQuestion> questions;
  final ExamStatus status;
  final List<Submission> submissions;
  final String schoolName;
  final int durationMinutes;
  final DateTime createdAt;

  /// Handed to the students enrolled in [classId], who sit it in the app.
  final bool assigned;

  /// When students must have submitted; null = no deadline.
  final DateTime? dueAt;

  const Exam({
    required this.id,
    required this.title,
    required this.classId,
    required this.subject,
    required this.questions,
    this.status = ExamStatus.draft,
    this.submissions = const [],
    this.schoolName = 'Northfield Academy',
    this.durationMinutes = 60,
    required this.createdAt,
    this.assigned = false,
    this.dueAt,
  });

  Exam copyWith({
    bool? assigned,
    DateTime? dueAt,
    bool clearDueAt = false,
    String? title,
    String? classId,
    List<ExamQuestion>? questions,
    ExamStatus? status,
    List<Submission>? submissions,
    String? schoolName,
    int? durationMinutes,
  }) => Exam(
    id: id,
    title: title ?? this.title,
    classId: classId ?? this.classId,
    subject: subject,
    questions: questions ?? this.questions,
    status: status ?? this.status,
    submissions: submissions ?? this.submissions,
    schoolName: schoolName ?? this.schoolName,
    durationMinutes: durationMinutes ?? this.durationMinutes,
    createdAt: createdAt,
    assigned: assigned ?? this.assigned,
    dueAt: clearDueAt ? null : (dueAt ?? this.dueAt),
  );

  /// Results from students who sat it in the app.
  int get onlineCount => submissions.where((s) => s.online).length;

  int get totalMarks => questions.fold<int>(0, (s, q) => s + q.marks);
}
