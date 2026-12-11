/**
 * Declarative description of every per-user collection the app syncs.
 *
 * Each field is `[jsonKey, column, type, options]`. The generic handlers in
 * resourceStore.js builds list / upsert / delete handlers from this, so
 * validation, ownership scoping (always `user_id = <caller>`) and the SQL stay
 * identical across collections.
 *
 * Types: text · int · bool · json · enum · ts
 * Options: required, max, min, nullable, values (enum), array (json), pattern (text RegExp),
 *          maxBytes (json), check (value → error reason or null),
 *          immutable (never changed by an update), default,
 *          readonly (server-managed: returned, never written by clients).
 *
 * A collection may set `roles` to limit it to those account types (403 otherwise).
 */

const text = (key, column, opts = {}) => [key, column, 'text', { max: 20_000, ...opts }];
const int = (key, column, opts = {}) => [key, column, 'int', { min: 0, max: 1_000_000, ...opts }];
const bool = (key, column, opts = {}) => [key, column, 'bool', opts];
const json = (key, column, opts = {}) => [key, column, 'json', opts];
const list = (key, column, opts = {}) => [key, column, 'json', { array: true, ...opts }];
const oneOf = (key, column, values, opts = {}) => [key, column, 'enum', { values, ...opts }];
const ts = (key, column, opts = {}) => [key, column, 'ts', { immutable: true, ...opts }];

const DATE = /^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/;
const TIME = /^([01]\d|2[0-3]):[0-5]\d$/;

const checkWeekdays = (v) =>
  v.length > 7 || v.some((d) => !Number.isInteger(d) || d < 1 || d > 7) ? 'must be days 1 (Mon) to 7 (Sun)' : null;

function checkOverrides(v) {
  const entries = Object.entries(v);
  if (entries.length > 1000) return 'has too many entries';
  for (const [day, o] of entries) {
    if (!DATE.test(day) || !o || typeof o !== 'object' || Array.isArray(o)) return 'has the wrong shape';
    if (o.status !== undefined && o.status !== null && !['completed', 'skipped'].includes(o.status)) return 'has an unknown status';
    if (o.date !== undefined && o.date !== null && !DATE.test(o.date)) return 'has a wrong date';
    if (o.time !== undefined && o.time !== null && !TIME.test(o.time)) return 'has a wrong time';
    if (o.durationMinutes !== undefined && o.durationMinutes !== null
      && (!Number.isInteger(o.durationMinutes) || o.durationMinutes < 5 || o.durationMinutes > 600)) return 'has a wrong duration';
  }
  return null;
}

export const RESOURCES = {
  notifications: {
    table: 'notifications',
    order: 'created_at DESC',
    fields: [
      text('title', 'title', { required: true, max: 300 }),
      text('body', 'body', { max: 2000 }),
      bool('read', 'read'),
      ts('time', 'created_at'),
    ],
  },
  docs: {
    table: 'library_docs',
    order: 'created_at DESC',
    fields: [
      text('title', 'title', { required: true, max: 300 }),
      text('subject', 'subject', { max: 120 }),
      int('pages', 'pages'),
      oneOf('kind', 'kind', ['pdf', 'image', 'note', 'link']),
      text('summary', 'summary', { max: 20_000 }),
      // Extracted text of the material; what the study chat answers from.
      text('content', 'content', { max: 12_000 }),
      list('topics', 'topics'),
      ts('addedAt', 'created_at'),
    ],
  },
  chat: {
    table: 'chat_messages',
    order: 'created_at ASC, id ASC',
    fields: [
      text('docId', 'doc_id', { max: 100 }),
      bool('fromUser', 'from_user', { required: true }),
      text('text', 'body', { max: 50_000 }),
      oneOf('source', 'source', ['notes', 'general', 'notFound'], { nullable: true }),
      list('citations', 'citations'),
      ts('time', 'created_at'),
    ],
  },
  flashcards: {
    table: 'flashcards',
    order: 'created_at ASC, id ASC',
    fields: [
      text('front', 'front', { required: true, max: 5000 }),
      text('back', 'back', { required: true, max: 10_000 }),
      text('source', 'source', { max: 300 }),
      bool('mastered', 'mastered'),
      ts('dueAt', 'due_at', { nullable: true, immutable: false }),
      int('intervalDays', 'interval_days', { max: 36_500 }),
      int('easeX100', 'ease_x100', { min: 130, max: 400, default: 250 }),
      int('reps', 'reps', { max: 100_000 }),
      int('lapses', 'lapses', { max: 100_000 }),
    ],
  },
  attempts: {
    table: 'quiz_attempts',
    order: 'created_at DESC',
    fields: [
      text('title', 'title', { required: true, max: 300 }),
      oneOf('kind', 'kind', ['practice', 'test']),
      list('questions', 'questions'),
      list('answers', 'answers'),
      int('durationSeconds', 'duration_seconds', { max: 86_400 }),
      bool('negativeMarking', 'negative_marking'),
      bool('hideExplanations', 'hide_explanations'),
      ts('date', 'created_at'),
    ],
  },
  quizzes: {
    table: 'saved_quizzes',
    order: 'created_at DESC',
    fields: [
      text('title', 'title', { required: true, max: 300 }),
      int('difficulty', 'difficulty', { min: 1, max: 3, default: 2 }),
      list('sourceNames', 'source_names'),
      list('questions', 'questions'),
      text('sourceText', 'source_text', { max: 60_000 }),
      list('lastAnswers', 'last_answers', { nullable: true }),
      int('attempts', 'attempts'),
      int('bestPercent', 'best_percent', { max: 100 }),
      ts('createdAt', 'created_at'),
    ],
  },
  // Study calendar: one row per session or recurring series. Dates/times are the student's wall clock
  // ('YYYY-MM-DD', 'HH:MM'), so a weekly 17:00 session stays at 17:00 across DST and time zones.
  // `overrides` holds per-occurrence changes keyed by the occurrence's original date:
  // { status: 'completed'|'skipped', date?, time?, durationMinutes?, cancelled?, at? }.
  schedule: {
    roles: ['student'],
    table: 'study_sessions',
    order: 'start_date ASC, start_time ASC, id ASC',
    fields: [
      text('subject', 'subject', { required: true, max: 80 }),
      text('title', 'title', { max: 120 }),
      text('notes', 'notes', { max: 1000 }),
      text('startDate', 'start_date', { required: true, max: 10, pattern: DATE }),
      text('startTime', 'start_time', { required: true, max: 5, pattern: TIME }),
      int('durationMinutes', 'duration_minutes', { min: 5, max: 600, default: 60 }),
      oneOf('repeat', 'repeat_rule', ['none', 'daily', 'weekly', 'monthly']),
      list('weekdays', 'weekdays', { check: checkWeekdays }),
      text('untilDate', 'until_date', { nullable: true, max: 10, pattern: DATE }),
      int('reminderMinutes', 'reminder_minutes', { nullable: true, max: 1440 }),
      json('overrides', 'overrides', { maxBytes: 60_000, check: checkOverrides }),
      ts('createdAt', 'created_at'),
    ],
  },
  classes: {
    roles: ['teacher'],
    table: 'classes',
    order: 'created_at ASC, id ASC',
    fields: [
      text('name', 'name', { required: true, max: 200 }),
      text('subject', 'subject', { max: 120 }),
      text('section', 'section', { max: 120 }),
      text('room', 'room', { max: 120 }),
      text('schedule', 'schedule', { max: 200 }),
      list('students', 'students'),
      text('joinCode', 'join_code', { readonly: true }),
    ],
  },
  lessons: {
    roles: ['teacher'],
    table: 'lesson_plans',
    order: 'created_at DESC',
    fields: [
      text('classId', 'class_id', { nullable: true, max: 100 }),
      text('title', 'title', { required: true, max: 300 }),
      text('subject', 'subject', { max: 120 }),
      text('grade', 'grade', { max: 120 }),
      int('durationMinutes', 'duration_minutes', { max: 1000, default: 45 }),
      list('objectives', 'objectives'),
      list('sections', 'sections'),
      ts('createdAt', 'created_at'),
    ],
  },
  exams: {
    roles: ['teacher'],
    table: 'exams',
    order: 'created_at DESC',
    fields: [
      text('classId', 'class_id', { max: 100 }),
      text('title', 'title', { required: true, max: 300 }),
      text('subject', 'subject', { max: 120 }),
      oneOf('status', 'status', ['draft', 'ready', 'grading', 'published']),
      text('schoolName', 'school_name', { max: 200 }),
      int('durationMinutes', 'duration_minutes', { max: 1000, default: 60 }),
      // Assigned = visible to students enrolled in classId, who sit it in the app.
      bool('assigned', 'assigned'),
      ts('dueAt', 'due_at', { nullable: true, immutable: false }),
      list('questions', 'questions'),
      list('submissions', 'submissions'),
      ts('createdAt', 'created_at'),
    ],
  },
  // Student question sets: MCQ + short + long questions generated from uploaded pages, with the
  // AI's answers, the student's own answers ({ [itemId]: { choice?, text? } }) and the AI's
  // marking of them ({ [itemId]: { marks, max, feedback } }).
  qsets: {
    roles: ['student'],
    table: 'question_sets',
    order: 'created_at DESC',
    fields: [
      text('title', 'title', { required: true, max: 300 }),
      text('subject', 'subject', { max: 120 }),
      list('sourceNames', 'source_names'),
      text('sourceText', 'source_text', { max: 60_000 }),
      list('items', 'items', { maxBytes: 1_500_000 }),
      oneOf('mode', 'mode', ['none', 'ai', 'manual']),
      json('studentAnswers', 'student_answers', { maxBytes: 500_000 }),
      json('evaluation', 'evaluation', { maxBytes: 300_000 }),
      ts('submittedAt', 'submitted_at', { nullable: true, immutable: false }),
      ts('createdAt', 'created_at'),
    ],
  },
  // Teacher question papers built from sections of MCQ / short / long questions with marks.
  papers: {
    roles: ['teacher'],
    table: 'question_papers',
    order: 'created_at DESC',
    fields: [
      text('title', 'title', { required: true, max: 300 }),
      text('subject', 'subject', { max: 120 }),
      text('grade', 'grade', { max: 120 }),
      text('chapter', 'chapter', { max: 200 }),
      text('schoolName', 'school_name', { max: 200 }),
      int('durationMinutes', 'duration_minutes', { max: 1000, default: 60 }),
      text('instructions', 'instructions', { max: 4000 }),
      list('items', 'items', { maxBytes: 1_000_000 }),
      oneOf('status', 'status', ['draft', 'final']),
      ts('createdAt', 'created_at'),
    ],
  },
  // Teacher question bank: one row per question, filed by subject → chapter → topic.
  bank: {
    roles: ['teacher'],
    table: 'bank_questions',
    order: 'created_at DESC, id ASC',
    fields: [
      oneOf('type', 'type', ['mcq', 'short', 'long']),
      text('text', 'text', { required: true, max: 4000 }),
      list('options', 'options', { maxBytes: 8000 }),
      int('correct', 'correct', { max: 9 }),
      text('answer', 'answer', { max: 8000 }),
      text('explanation', 'explanation', { max: 4000 }),
      text('subject', 'subject', { max: 120 }),
      text('chapter', 'chapter', { max: 200 }),
      text('topic', 'topic', { max: 200 }),
      int('difficulty', 'difficulty', { min: 1, max: 3, default: 2 }),
      int('marks', 'marks', { max: 100, default: 1 }),
      oneOf('origin', 'origin', ['manual', 'ai']),
      ts('createdAt', 'created_at'),
    ],
  },
};
