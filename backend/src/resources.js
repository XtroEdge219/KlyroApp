/**
 * Declarative description of every per-user collection the app syncs.
 *
 * Each field is `[jsonKey, column, type, options]`. The generic router in
 * routes/resources.js builds list / upsert / delete handlers from this, so
 * validation, ownership scoping (always `user_id = <caller>`) and the SQL stay
 * identical across collections.
 *
 * Types: text · int · bool · json · enum · ts
 * Options: required, max, min, nullable, values (enum), array (json),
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
};
