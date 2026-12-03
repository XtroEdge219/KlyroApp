import crypto from 'node:crypto';
import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { query } from '../db.js';
import { badRequest, HttpError, notFound } from '../http.js';
import { requireRole } from '../security.js';

/**
 * Teacher ⇄ student relationship.
 *
 * Teachers own classes (see the `classes` resource) and each class has a join
 * code. Students enrol with that code and can then see which classes they are
 * in. Teachers can see and remove the students enrolled in their own classes.
 * Nobody can read another account's classes by id: every query is scoped to
 * the caller either as the owning teacher or as the enrolled student.
 */
export const classroomRouter = Router();

const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // no 0/O/1/I
const newCode = () =>
  Array.from({ length: 8 }, () => CODE_ALPHABET[crypto.randomInt(CODE_ALPHABET.length)]).join('');

const cleanJoinCode = (value) => {
  const code = typeof value === 'string' ? value.replace(/[\s-]/g, '').toUpperCase() : '';
  if (!/^[A-Z0-9]{8}$/.test(code)) throw badRequest('Enter the 8-character class code.', 'invalid_code');
  return code;
};

const enrolment = (row) => ({
  code: row.join_code,
  name: row.name,
  subject: row.subject,
  section: row.section,
  room: row.room,
  schedule: row.schedule,
  teacherName: row.teacher_name,
  joinedAt: row.joined_at.toISOString(),
});

export async function listEnrollments(studentId) {
  const { rows } = await query(
    `SELECT c.join_code, c.name, c.subject, c.section, c.room, c.schedule,
            t.name AS teacher_name, m.joined_at
       FROM class_members m
       JOIN classes c ON c.user_id = m.teacher_id AND c.id = m.class_id
       JOIN users t ON t.id = m.teacher_id
      WHERE m.student_id = $1
      ORDER BY m.joined_at DESC`,
    [studentId],
  );
  return rows.map(enrolment);
}

// ───────── Student side ─────────

const joinLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 20,
  keyGenerator: (req) => req.userId,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  message: { error: { message: 'Too many tries. Wait a few minutes.', code: 'rate_limited' } },
});

classroomRouter.get('/enrollments', requireRole('student'), async (req, res) => {
  res.json({ items: await listEnrollments(req.userId) });
});

classroomRouter.post('/enrollments', requireRole('student'), joinLimiter, async (req, res) => {
  const code = cleanJoinCode(req.body.code);
  const { rows } = await query('SELECT user_id, id FROM classes WHERE join_code = $1', [code]);
  const cls = rows[0];
  if (!cls) throw new HttpError(404, 'No class matches that code. Check it with your teacher.', 'class_not_found');
  await query(
    `INSERT INTO class_members (teacher_id, class_id, student_id) VALUES ($1, $2, $3)
     ON CONFLICT DO NOTHING`,
    [cls.user_id, cls.id, req.userId],
  );
  const joined = (await listEnrollments(req.userId)).find((e) => e.code === code);
  res.status(201).json(joined);
});

classroomRouter.delete('/enrollments/:code', requireRole('student'), async (req, res) => {
  const { rowCount } = await query(
    `DELETE FROM class_members m USING classes c
      WHERE m.student_id = $1 AND c.join_code = $2
        AND c.user_id = m.teacher_id AND c.id = m.class_id`,
    [req.userId, req.params.code.toUpperCase()],
  );
  if (!rowCount) throw notFound();
  res.json({ ok: true });
});

// ───────── Teacher side ─────────

async function ownClass(teacherId, classId) {
  const { rows } = await query('SELECT id FROM classes WHERE user_id = $1 AND id = $2', [
    teacherId,
    classId,
  ]);
  if (!rows[0]) throw notFound('Class not found.');
}

classroomRouter.get('/classes/:id/members', requireRole('teacher'), async (req, res) => {
  await ownClass(req.userId, req.params.id);
  const { rows } = await query(
    `SELECT u.id, u.name, u.email, u.avatar_updated_at, m.joined_at FROM class_members m
       JOIN users u ON u.id = m.student_id
      WHERE m.teacher_id = $1 AND m.class_id = $2
      ORDER BY lower(u.name)`,
    [req.userId, req.params.id],
  );
  res.json({
    items: rows.map((r) => ({
      id: r.id,
      name: r.name,
      email: r.email,
      avatarUpdatedAt: r.avatar_updated_at?.toISOString() ?? null,
      joinedAt: r.joined_at.toISOString(),
    })),
  });
});

classroomRouter.delete(
  '/classes/:id/members/:studentId',
  requireRole('teacher'),
  async (req, res) => {
    await ownClass(req.userId, req.params.id);
    if (!/^[0-9a-f-]{36}$/i.test(req.params.studentId)) throw notFound();
    const { rowCount } = await query(
      'DELETE FROM class_members WHERE teacher_id = $1 AND class_id = $2 AND student_id = $3',
      [req.userId, req.params.id, req.params.studentId],
    );
    if (!rowCount) throw notFound();
    res.json({ ok: true });
  },
);

// New code; the old one stops working, current members stay enrolled.
classroomRouter.post('/classes/:id/regenerate-code', requireRole('teacher'), async (req, res) => {
  const { rows } = await query(
    'UPDATE classes SET join_code = $3 WHERE user_id = $1 AND id = $2 RETURNING join_code',
    [req.userId, req.params.id, newCode()],
  );
  if (!rows[0]) throw notFound('Class not found.');
  res.json({ joinCode: rows[0].join_code });
});

// ───────── Assignments (teacher → class → student) ─────────
//
// A teacher marks an exam `assigned` (generic `exams` resource). Enrolled
// students list those exams, fetch the paper without its answer key, and submit
// once. The server grades; correct answers are revealed only after the due date
// (or at once when there is none), so a student cannot pass the key on.

const GRACE_MS = 60_000; // clock skew + slow uploads
const CLOSED_CODE = 'assignment_closed';

/** Throws unless [body] describes an exam that can be handed to a class. */
export async function assertAssignable(teacherId, body) {
  if (typeof body.classId !== 'string' || !body.classId) {
    throw badRequest('Choose a class before assigning this test.', 'no_class');
  }
  await ownClass(teacherId, body.classId);
  const qs = Array.isArray(body.questions) ? body.questions : [];
  if (!qs.length) throw badRequest('Add questions before assigning this test.', 'no_questions');
  for (const q of qs) {
    const ok =
      q &&
      typeof q.text === 'string' &&
      q.text.trim() &&
      Array.isArray(q.options) &&
      q.options.length >= 2 &&
      Number.isInteger(q.correct) &&
      q.correct >= 0 &&
      q.correct < q.options.length;
    if (!ok) throw badRequest('Every question needs text, options and a correct answer.', 'bad_question');
  }
}

/** Tells the class a test arrived. Safe to repeat (re-assigning re-notifies). */
export async function notifyAssigned(teacherId, exam) {
  const due = exam.due_at ? ` · due ${exam.due_at.toISOString().slice(0, 10)}` : '';
  await query(
    `INSERT INTO notifications (user_id, id, title, body)
     SELECT m.student_id, $3, $4, $5 FROM class_members m
      WHERE m.teacher_id = $1 AND m.class_id = $2
     ON CONFLICT (user_id, id) DO UPDATE
       SET title = EXCLUDED.title, body = EXCLUDED.body, read = false, created_at = now()`,
    [
      teacherId,
      exam.class_id,
      `assigned-${exam.id}`.slice(0, 100),
      `New test: ${exam.title}`.slice(0, 300),
      `${exam.subject || 'Class test'}${due}`,
    ],
  );
}

const splitRef = (ref) => {
  const i = ref.indexOf(':');
  const teacherId = ref.slice(0, i);
  const examId = ref.slice(i + 1);
  if (i < 1 || !examId || !/^[0-9a-f-]{36}$/i.test(teacherId)) throw notFound('Assignment not found.');
  return { teacherId, examId };
};

const isClosed = (dueAt) => !!dueAt && Date.now() > dueAt.getTime() + GRACE_MS;
const answersRevealed = (dueAt) => !dueAt || Date.now() > dueAt.getTime();
const marksOf = (q) => (Number.isInteger(q.marks) && q.marks > 0 ? q.marks : 1);

const summary = (r) => ({
  ref: `${r.teacher_id}:${r.id}`,
  examId: r.id,
  title: r.title,
  subject: r.subject,
  className: r.class_name,
  classCode: r.join_code,
  teacherName: r.teacher_name,
  durationMinutes: r.duration_minutes,
  dueAt: r.due_at ? r.due_at.toISOString() : null,
  questionCount: r.questions.length,
  totalMarks: r.questions.reduce((s, q) => s + marksOf(q), 0),
  closed: isClosed(r.due_at),
  submission: r.submitted_at
    ? {
        score: r.score,
        total: r.total,
        durationSeconds: r.duration_seconds,
        submittedAt: r.submitted_at.toISOString(),
        revealed: answersRevealed(r.due_at),
      }
    : null,
});

const ASSIGNMENT_SQL = `
  SELECT e.user_id AS teacher_id, e.id, e.title, e.subject, e.duration_minutes, e.due_at, e.questions,
         e.created_at, c.name AS class_name, c.join_code, t.name AS teacher_name,
         s.answers, s.score, s.total, s.duration_seconds, s.submitted_at
    FROM class_members m
    JOIN exams e ON e.user_id = m.teacher_id AND e.class_id = m.class_id AND e.assigned
    JOIN classes c ON c.user_id = m.teacher_id AND c.id = m.class_id
    JOIN users t ON t.id = m.teacher_id
    LEFT JOIN exam_submissions s
      ON s.teacher_id = e.user_id AND s.exam_id = e.id AND s.student_id = m.student_id
   WHERE m.student_id = $1`;

export async function listAssignments(studentId) {
  const { rows } = await query(
    `${ASSIGNMENT_SQL} ORDER BY (s.submitted_at IS NOT NULL), e.due_at ASC NULLS LAST, e.created_at DESC`,
    [studentId],
  );
  return rows.map(summary);
}

async function findAssignment(studentId, ref) {
  const { teacherId, examId } = splitRef(ref);
  const { rows } = await query(`${ASSIGNMENT_SQL} AND e.user_id = $2 AND e.id = $3`, [
    studentId,
    teacherId,
    examId,
  ]);
  if (!rows[0]) throw notFound('Assignment not found.');
  return rows[0];
}

classroomRouter.get('/assignments', requireRole('student'), async (req, res) => {
  res.json({ items: await listAssignments(req.userId) });
});

// The paper. The answer key comes only once submitted and revealed.
classroomRouter.get('/assignments/:ref', requireRole('student'), async (req, res) => {
  const r = await findAssignment(req.userId, req.params.ref);
  const reveal = r.submitted_at && answersRevealed(r.due_at);
  if (!r.submitted_at && isClosed(r.due_at)) {
    throw new HttpError(403, 'This test is closed.', CLOSED_CODE);
  }
  res.json({
    ...summary(r),
    questions: r.questions.map((q) => ({
      id: q.id,
      topic: q.topic ?? '',
      text: q.text,
      options: q.options,
      marks: marksOf(q),
      ...(reveal ? { correct: q.correct } : {}),
    })),
    ...(r.submitted_at ? { answers: r.answers } : {}),
  });
});

classroomRouter.post('/assignments/:ref/submit', requireRole('student'), async (req, res) => {
  const r = await findAssignment(req.userId, req.params.ref);
  if (r.submitted_at) throw new HttpError(409, 'You already submitted this test.', 'already_submitted');
  if (isClosed(r.due_at)) throw new HttpError(403, 'This test is closed.', CLOSED_CODE);

  const raw = Array.isArray(req.body.answers) ? req.body.answers : [];
  if (raw.length !== r.questions.length) throw badRequest('Answer every question slot.', 'bad_answers');
  const answers = raw.map((a, i) => {
    if (a === null || a === undefined) return null;
    if (!Number.isInteger(a) || a < 0 || a >= r.questions[i].options.length) {
      throw badRequest('An answer is out of range.', 'bad_answers');
    }
    return a;
  });
  const score = r.questions.reduce((s, q, i) => s + (answers[i] === q.correct ? marksOf(q) : 0), 0);
  const total = r.questions.reduce((s, q) => s + marksOf(q), 0);
  const seconds = Number.isInteger(req.body.durationSeconds)
    ? Math.min(Math.max(req.body.durationSeconds, 0), 86_400)
    : 0;

  const ins = await query(
    `INSERT INTO exam_submissions (teacher_id, exam_id, student_id, answers, score, total, duration_seconds)
     VALUES ($1, $2, $3, $4::jsonb, $5, $6, $7) ON CONFLICT DO NOTHING RETURNING submitted_at`,
    [r.teacher_id, r.id, req.userId, JSON.stringify(answers), score, total, seconds],
  );
  if (!ins.rows[0]) throw new HttpError(409, 'You already submitted this test.', 'already_submitted');

  const reveal = answersRevealed(r.due_at);
  res.status(201).json({
    score,
    total,
    durationSeconds: seconds,
    submittedAt: ins.rows[0].submitted_at.toISOString(),
    revealed: reveal,
    answers,
    ...(reveal ? { correct: r.questions.map((q) => q.correct) } : {}),
  });
});

// Teacher: every online result for the caller's exams (scanned sheets live in
// the exam itself).
export async function listExamSubmissions(teacherId) {
  const { rows } = await query(
    `SELECT s.exam_id, s.student_id, u.name, s.answers, s.score, s.total, s.duration_seconds, s.submitted_at
       FROM exam_submissions s JOIN users u ON u.id = s.student_id
      WHERE s.teacher_id = $1 ORDER BY s.submitted_at`,
    [teacherId],
  );
  return rows.map((r) => ({
    examId: r.exam_id,
    studentId: r.student_id,
    studentName: r.name,
    answers: r.answers,
    score: r.score,
    total: r.total,
    durationSeconds: r.duration_seconds,
    submittedAt: r.submitted_at.toISOString(),
  }));
}

classroomRouter.get('/submissions', requireRole('teacher'), async (req, res) => {
  res.json({ items: await listExamSubmissions(req.userId) });
});
