/// JSON ⇄ model conversion for the StudyBuddy API.
library;

import '../../../models/models.dart';

typedef Json = Map<String, Object?>;

String _iso(DateTime t) => t.toUtc().toIso8601String();

DateTime _time(Object? v) =>
    (v is String ? DateTime.tryParse(v) : null)?.toLocal() ?? DateTime.now();

List<T> _list<T>(Object? v, T Function(Json) f) => [
  for (final e in (v as List? ?? const []))
    f((e as Map).cast<String, Object?>()),
];

List<String> _strings(Object? v) => [
  for (final e in (v as List? ?? const [])) '$e',
];

T _byName<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

// ───────── Profile & settings ─────────

UserProfile userFromApi(Json j) => UserProfile(
  name: j['name'] as String? ?? '',
  email: j['email'] as String? ?? '',
  role: _byName(UserRole.values, j['role'], UserRole.student),
  affiliation: j['affiliation'] as String? ?? '',
  institution: j['institution'] as String? ?? '',
  subjects: _strings(j['subjects']),
  studyGoal: j['studyGoal'] as String? ?? '',
  dailyGoalMinutes: j['dailyGoalMinutes'] as int? ?? 0,
  hasPassword: j['hasPassword'] as bool? ?? true,
);

Json profileToApi(UserProfile p) => {
  'name': p.name,
  'role': p.role.name,
  'affiliation': p.affiliation,
  'institution': p.institution,
  'subjects': p.subjects,
  'studyGoal': p.studyGoal,
  'dailyGoalMinutes': p.dailyGoalMinutes,
};

Json settingsToApi(AppSettings s) => {
  'appearance': s.appearance.name,
  'pushNotifications': s.pushNotifications,
  'studyReminders': s.studyReminders,
  'groundedAnswersOnly': s.groundedAnswersOnly,
  'haptics': s.haptics,
  'offlineNotes': s.offlineNotes,
  'cameraPermission': s.cameraPermission,
  'micPermission': s.micPermission,
  'notificationPermission': s.notificationPermission,
  'autoPracticeQuiz': s.autoPracticeQuiz,
  'reminderMinutes': s.reminderMinutes,
};

/// Keys the server hasn't stored yet keep their value from [base].
AppSettings settingsFromApi(Object? raw, AppSettings base) {
  final j = raw is Map
      ? raw.cast<String, Object?>()
      : const <String, Object?>{};
  bool b(String k, bool fallback) => j[k] is bool ? j[k]! as bool : fallback;
  return AppSettings(
    appearance: _byName(
      AppearanceMode.values,
      j['appearance'],
      base.appearance,
    ),
    pushNotifications: b('pushNotifications', base.pushNotifications),
    studyReminders: b('studyReminders', base.studyReminders),
    groundedAnswersOnly: b('groundedAnswersOnly', base.groundedAnswersOnly),
    haptics: b('haptics', base.haptics),
    offlineNotes: b('offlineNotes', base.offlineNotes),
    cameraPermission: b('cameraPermission', base.cameraPermission),
    micPermission: b('micPermission', base.micPermission),
    notificationPermission: b(
      'notificationPermission',
      base.notificationPermission,
    ),
    autoPracticeQuiz: b('autoPracticeQuiz', base.autoPracticeQuiz),
    reminderMinutes: j['reminderMinutes'] is int
        ? (j['reminderMinutes']! as int).clamp(0, 1439)
        : base.reminderMinutes,
  );
}

// ───────── Notifications ─────────

Json notificationToApi(AppNotification n) => {
  'title': n.title,
  'body': n.body,
  'read': n.read,
  'time': _iso(n.time),
};

AppNotification notificationFromApi(Json j) => AppNotification(
  id: j['id']! as String,
  title: j['title'] as String? ?? '',
  body: j['body'] as String? ?? '',
  time: _time(j['time']),
  read: j['read'] as bool? ?? false,
);

// ───────── Student ─────────

Json docToApi(LibraryDoc d) => {
  'title': d.title,
  'subject': d.subject,
  'pages': d.pages,
  'kind': d.kind.name,
  'summary': d.summary,
  'content': d.content,
  'topics': d.topics,
  'addedAt': _iso(d.addedAt),
};

LibraryDoc docFromApi(Json j) => LibraryDoc(
  id: j['id']! as String,
  title: j['title'] as String? ?? '',
  subject: j['subject'] as String? ?? '',
  pages: j['pages'] as int? ?? 0,
  kind: _byName(DocKind.values, j['kind'], DocKind.pdf),
  addedAt: _time(j['addedAt']),
  summary: j['summary'] as String? ?? '',
  topics: _strings(j['topics']),
  content: j['content'] as String? ?? '',
);

Json chatToApi(String docId, ChatMessage m) => {
  'docId': docId,
  'fromUser': m.fromUser,
  'text': m.text,
  'source': m.source?.name,
  'citations': m.citations,
  'time': _iso(m.time),
};

/// Returns the document id (`''` = general chat) with the message.
(String, ChatMessage) chatFromApi(Json j) => (
  j['docId'] as String? ?? '',
  ChatMessage(
    id: j['id']! as String,
    fromUser: j['fromUser'] as bool? ?? false,
    text: j['text'] as String? ?? '',
    source: j['source'] == null
        ? null
        : _byName(AnswerSource.values, j['source'], AnswerSource.general),
    citations: _strings(j['citations']),
    time: _time(j['time']),
  ),
);

Json flashcardToApi(Flashcard c) => {
  'front': c.front,
  'back': c.back,
  'source': c.source,
  'mastered': c.mastered,
  if (c.dueAt != null) 'dueAt': _iso(c.dueAt!),
  'intervalDays': c.intervalDays,
  'easeX100': c.easeX100,
  'reps': c.reps,
  'lapses': c.lapses,
};

Flashcard flashcardFromApi(Json j) => Flashcard(
  id: j['id']! as String,
  front: j['front'] as String? ?? '',
  back: j['back'] as String? ?? '',
  source: j['source'] as String? ?? '',
  mastered: j['mastered'] as bool? ?? false,
  dueAt: j['dueAt'] is String
      ? DateTime.tryParse(j['dueAt']! as String)?.toLocal()
      : null,
  intervalDays: (j['intervalDays'] as num?)?.toInt() ?? 0,
  easeX100: (j['easeX100'] as num?)?.toInt() ?? 250,
  reps: (j['reps'] as num?)?.toInt() ?? 0,
  lapses: (j['lapses'] as num?)?.toInt() ?? 0,
);

Json attemptToApi(QuizAttempt a) => {
  'title': a.title,
  'kind': a.kind.name,
  'questions': [for (final q in a.questions) q.toJson()],
  'answers': a.answers,
  'durationSeconds': a.durationSeconds,
  'negativeMarking': a.negativeMarking,
  'hideExplanations': a.hideExplanations,
  'date': _iso(a.date),
};

QuizAttempt attemptFromApi(Json j) => QuizAttempt(
  id: j['id']! as String,
  title: j['title'] as String? ?? '',
  kind: _byName(AttemptKind.values, j['kind'], AttemptKind.practice),
  date: _time(j['date']),
  questions: _list(j['questions'], McqQuestion.fromJson),
  answers: [for (final a in (j['answers'] as List? ?? const [])) a as int?],
  durationSeconds: j['durationSeconds'] as int? ?? 0,
  negativeMarking: j['negativeMarking'] as bool? ?? false,
  hideExplanations: j['hideExplanations'] as bool? ?? false,
);

// Saved AI quizzes already have toJson / fromJson on the model.

// ───────── Teacher ─────────

Json classToApi(ClassRoom c) => {
  'name': c.name,
  'subject': c.subject,
  'section': c.section,
  'room': c.room,
  'schedule': c.schedule,
  'students': [
    for (final s in c.students)
      {
        'id': s.id,
        'name': s.name,
        'average': s.average,
        'attendance': s.attendance,
      },
  ],
};

ClassRoom classFromApi(Json j) => ClassRoom(
  id: j['id']! as String,
  name: j['name'] as String? ?? '',
  subject: j['subject'] as String? ?? '',
  section: j['section'] as String? ?? '',
  room: j['room'] as String? ?? '',
  schedule: j['schedule'] as String? ?? '',
  joinCode: j['joinCode'] as String? ?? '',
  students: _list(
    j['students'],
    (s) => ClassStudent(
      id: s['id'] as String? ?? '',
      name: s['name'] as String? ?? '',
      average: s['average'] as int? ?? 0,
      attendance: s['attendance'] as int? ?? 95,
    ),
  ),
);

Enrollment enrollmentFromApi(Json j) => Enrollment(
  code: j['code']! as String,
  name: j['name'] as String? ?? '',
  subject: j['subject'] as String? ?? '',
  section: j['section'] as String? ?? '',
  room: j['room'] as String? ?? '',
  schedule: j['schedule'] as String? ?? '',
  teacherName: j['teacherName'] as String? ?? '',
  joinedAt: _time(j['joinedAt']),
);

ClassMember memberFromApi(Json j) => ClassMember(
  id: j['id']! as String,
  name: j['name'] as String? ?? '',
  email: j['email'] as String? ?? '',
  joinedAt: _time(j['joinedAt']),
  avatarUpdatedAt: j['avatarUpdatedAt'] == null
      ? null
      : _time(j['avatarUpdatedAt']),
);

DeviceSession sessionFromApi(Json j) => DeviceSession(
  id: j['id']! as String,
  device: j['device'] as String? ?? 'Unknown device',
  createdAt: _time(j['createdAt']),
  lastUsedAt: _time(j['lastUsedAt']),
  current: j['current'] as bool? ?? false,
);

Json lessonToApi(LessonPlan l) => {
  'classId': l.classId,
  'title': l.title,
  'subject': l.subject,
  'grade': l.grade,
  'durationMinutes': l.durationMinutes,
  'objectives': l.objectives,
  'sections': [
    for (final s in l.sections)
      {'title': s.title, 'minutes': s.minutes, 'body': s.body},
  ],
  'createdAt': _iso(l.createdAt),
};

LessonPlan lessonFromApi(Json j) => LessonPlan(
  id: j['id']! as String,
  title: j['title'] as String? ?? '',
  subject: j['subject'] as String? ?? '',
  grade: j['grade'] as String? ?? '',
  durationMinutes: j['durationMinutes'] as int? ?? 45,
  objectives: _strings(j['objectives']),
  sections: _list(
    j['sections'],
    (s) => LessonSection(
      title: s['title'] as String? ?? '',
      minutes: s['minutes'] as int? ?? 0,
      body: s['body'] as String? ?? '',
    ),
  ),
  createdAt: _time(j['createdAt']),
  classId: j['classId'] as String?,
);

Json _examQuestionToApi(ExamQuestion q) => {
  'id': q.id,
  'topic': q.topic,
  'text': q.text,
  'options': q.options,
  'correct': q.correct,
  'marks': q.marks,
};

ExamQuestion _examQuestionFromApi(Json q) => ExamQuestion(
  id: q['id'] as String? ?? '',
  topic: q['topic'] as String? ?? '',
  text: q['text'] as String? ?? '',
  options: _strings(q['options']),
  correct: q['correct'] as int? ?? 0,
  marks: q['marks'] as int? ?? 1,
);

Json _submissionToApi(Submission s) => {
  'id': s.id,
  'studentName': s.studentName,
  'answers': s.answers,
  'overrides': {for (final e in s.overrides.entries) '${e.key}': e.value},
  'flagged': s.flagged.toList()..sort(),
  'reviewed': s.reviewed,
};

Submission _submissionFromApi(Json s) => Submission(
  id: s['id'] as String? ?? '',
  studentName: s['studentName'] as String? ?? '',
  answers: [for (final a in (s['answers'] as List? ?? const [])) a as int?],
  overrides: {
    for (final e in ((s['overrides'] as Map?) ?? const {}).entries)
      if (int.tryParse('${e.key}') != null && e.value is bool)
        int.parse('${e.key}'): e.value as bool,
  },
  flagged: {for (final i in (s['flagged'] as List? ?? const [])) i as int},
  reviewed: s['reviewed'] as bool? ?? false,
);

Json examToApi(Exam e) => {
  'classId': e.classId,
  'title': e.title,
  'subject': e.subject,
  'status': e.status.name,
  'schoolName': e.schoolName,
  'durationMinutes': e.durationMinutes,
  'questions': [for (final q in e.questions) _examQuestionToApi(q)],
  // Online results are the server's; the teacher app only keeps copies.
  'submissions': [
    for (final s in e.submissions)
      if (!s.online) _submissionToApi(s),
  ],
  'assigned': e.assigned,
  'dueAt': e.dueAt == null ? null : _iso(e.dueAt!),
  'createdAt': _iso(e.createdAt),
};

Exam examFromApi(Json j) => Exam(
  id: j['id']! as String,
  title: j['title'] as String? ?? '',
  classId: j['classId'] as String? ?? '',
  subject: j['subject'] as String? ?? '',
  questions: _list(j['questions'], _examQuestionFromApi),
  status: _byName(ExamStatus.values, j['status'], ExamStatus.draft),
  submissions: _list(j['submissions'], _submissionFromApi),
  schoolName: j['schoolName'] as String? ?? '',
  durationMinutes: j['durationMinutes'] as int? ?? 60,
  createdAt: _time(j['createdAt']),
  assigned: j['assigned'] as bool? ?? false,
  dueAt: j['dueAt'] is String ? DateTime.tryParse(j['dueAt']! as String)?.toLocal() : null,
);

// ───────────── Study Calendar / Schedule ─────────────

Map<String, dynamic> scheduleToApi(StudySession s) => {
  'subject': s.subject,
  'title': s.title,
  'notes': s.notes,
  'startDate': s.startDate,
  'startTime': s.startTime,
  'durationMinutes': s.durationMinutes,
  'repeat': s.repeat.name,
  'weekdays': s.weekdays,
  if (s.untilDate != null) 'untilDate': s.untilDate,
  if (s.reminderMinutes != null) 'reminderMinutes': s.reminderMinutes,
  'overrides': {
    for (final e in s.overrides.entries) e.key: e.value.toJson(),
  },
  'createdAt': _iso(s.createdAt),
};

StudySession scheduleFromApi(Json j) {
  final rawRepeat = j['repeat'] as String? ?? 'none';
  final repeat = RepeatRule.values.firstWhere(
    (r) => r.name == rawRepeat,
    orElse: () => RepeatRule.none,
  );

  final rawOverrides = j['overrides'];
  final overrides = <String, SessionOverride>{};
  if (rawOverrides is Map) {
    for (final e in rawOverrides.entries) {
      if (e.value is Map) {
        try {
          overrides[e.key.toString()] = SessionOverride.fromJson(
            (e.value as Map).cast<String, dynamic>(),
          );
        } catch (_) {}
      }
    }
  }

  final rawWeekdays = j['weekdays'];
  final weekdays = <int>[];
  if (rawWeekdays is List) {
    for (final w in rawWeekdays) {
      if (w is num) weekdays.add(w.toInt());
    }
  }

  return StudySession(
    id: j['id']! as String,
    subject: j['subject'] as String? ?? '',
    title: j['title'] as String? ?? '',
    notes: j['notes'] as String? ?? '',
    startDate: j['startDate'] as String? ?? '',
    startTime: j['startTime'] as String? ?? '09:00',
    durationMinutes: (j['durationMinutes'] as num?)?.toInt() ?? 60,
    repeat: repeat,
    weekdays: weekdays,
    untilDate: j['untilDate'] as String?,
    reminderMinutes: (j['reminderMinutes'] as num?)?.toInt(),
    overrides: overrides,
    createdAt: _time(j['createdAt']),
  );
}

/// Parses a list response item-by-item, skipping entries it can't read.
List<T> parseAll<T>(Object? raw, T Function(Json) from) {
  final out = <T>[];
  for (final e in (raw as List? ?? const [])) {
    try {
      out.add(from((e as Map).cast<String, Object?>()));
    } catch (_) {
      // A damaged row must not block the rest of the account.
    }
  }
  return out;
}
