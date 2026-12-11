import { query } from '../db.js';
import { notFound } from '../http.js';
import { regenerateJoinCode, removeMember } from '../classroom.js';
import { audit } from './auth.js';
import { containsPattern, pageOf, pageParams, uuidParam } from './common.js';

// The panel's Classes page: every teacher's classes, who joined them, the tests handed out and the results.
// Admins can issue a new join code (the old one stops working) and take a student out of a class; both audited.

const classId = (value) => {
  const id = String(value ?? '');
  if (!id || id.length > 200) throw notFound('Class not found.');
  return id;
};

// GET /api/admin/classes?q=&teacher=<userId>&page=
export async function listClasses(req) {
  const params = [];
  const where = [];
  if (typeof req.query.q === 'string' && req.query.q.trim()) {
    params.push(containsPattern(req.query.q), req.query.q.trim().replace(/[\s-]/g, '').toUpperCase());
    const like = `$${params.length - 1}`;
    where.push(`(c.name ILIKE ${like} OR c.subject ILIKE ${like} OR c.section ILIKE ${like} OR t.email ILIKE ${like} OR t.name ILIKE ${like} OR c.join_code = $${params.length})`);
  }
  if (req.query.teacher) {
    params.push(uuidParam(req.query.teacher));
    where.push(`c.user_id = $${params.length}`);
  }
  const paging = pageParams(req.query, { def: 20 });
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT c.user_id, c.id, c.name, c.subject, c.section, c.join_code, c.created_at,
            t.email AS teacher_email, t.name AS teacher_name,
            jsonb_array_length(CASE WHEN jsonb_typeof(c.students) = 'array' THEN c.students ELSE '[]' END)::int AS roster,
            (SELECT count(*)::int FROM class_members m WHERE m.teacher_id = c.user_id AND m.class_id = c.id) AS members,
            (SELECT count(*)::int FROM exams e WHERE e.user_id = c.user_id AND e.class_id = c.id) AS exams,
            (SELECT count(*)::int FROM exams e WHERE e.user_id = c.user_id AND e.class_id = c.id AND e.assigned) AS assigned,
            (SELECT count(*)::int FROM exam_submissions s JOIN exams e ON e.user_id = s.teacher_id AND e.id = s.exam_id
              WHERE e.user_id = c.user_id AND e.class_id = c.id) AS submissions,
            count(*) OVER ()::int AS total
       FROM classes c JOIN users t ON t.id = c.user_id
      ${where.length ? `WHERE ${where.join(' AND ')}` : ''}
      ORDER BY c.created_at DESC, c.id
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return pageOf(
    rows.map((r) => ({
      teacherId: r.user_id,
      id: r.id,
      name: r.name,
      subject: r.subject,
      section: r.section,
      joinCode: r.join_code,
      teacher: { id: r.user_id, email: r.teacher_email, name: r.teacher_name },
      roster: r.roster,
      members: r.members,
      exams: r.exams,
      assigned: r.assigned,
      submissions: r.submissions,
      createdAt: r.created_at.toISOString(),
    })),
    rows[0]?.total ?? 0,
    paging,
  );
}

// GET /api/admin/classes/summary
export async function classesSummary() {
  const { rows } = await query(
    `SELECT (SELECT count(*)::int FROM classes) AS classes,
            (SELECT count(DISTINCT user_id)::int FROM classes) AS teachers,
            (SELECT count(*)::int FROM class_members) AS enrolments,
            (SELECT count(DISTINCT student_id)::int FROM class_members) AS students,
            (SELECT count(*)::int FROM exams WHERE assigned) AS assigned,
            (SELECT count(*)::int FROM exam_submissions) AS submissions,
            (SELECT count(*)::int FROM exam_submissions WHERE submitted_at >= now() - interval '7 days') AS "submissionsWeek",
            (SELECT round(avg(100.0 * score / total))::int FROM exam_submissions WHERE total > 0) AS "avgPercent"`,
  );
  return rows[0];
}

async function loadClass(req) {
  const teacherId = uuidParam(req.params.teacherId);
  const { rows } = await query(
    `SELECT c.*, t.email AS teacher_email, t.name AS teacher_name FROM classes c JOIN users t ON t.id = c.user_id
      WHERE c.user_id = $1 AND c.id = $2`,
    [teacherId, classId(req.params.id)],
  );
  if (!rows[0]) throw notFound('Class not found.');
  return rows[0];
}

const percent = (score, total) => (total > 0 ? Math.round((100 * score) / total) : null);

// GET /api/admin/classes/:teacherId/:id — the class, its members, its tests and their results.
export async function getClass(req) {
  const c = await loadClass(req);
  const [members, exams, submissions] = await Promise.all([
    query(
      `SELECT u.id, u.email, u.name, u.avatar_updated_at IS NOT NULL AS has_avatar, m.joined_at,
              (SELECT count(*)::int FROM exam_submissions s JOIN exams e ON e.user_id = s.teacher_id AND e.id = s.exam_id
                WHERE s.student_id = u.id AND e.user_id = m.teacher_id AND e.class_id = m.class_id) AS submitted
         FROM class_members m JOIN users u ON u.id = m.student_id
        WHERE m.teacher_id = $1 AND m.class_id = $2 ORDER BY lower(u.name), u.email`,
      [c.user_id, c.id],
    ),
    query(
      `SELECT e.id, e.title, e.subject, e.status, e.assigned, e.due_at, e.duration_minutes, e.created_at,
              jsonb_array_length(CASE WHEN jsonb_typeof(e.questions) = 'array' THEN e.questions ELSE '[]' END)::int AS questions,
              (SELECT count(*)::int FROM exam_submissions s WHERE s.teacher_id = e.user_id AND s.exam_id = e.id) AS submissions,
              (SELECT round(avg(100.0 * s.score / s.total))::int FROM exam_submissions s
                WHERE s.teacher_id = e.user_id AND s.exam_id = e.id AND s.total > 0) AS avg_percent
         FROM exams e WHERE e.user_id = $1 AND e.class_id = $2 ORDER BY e.created_at DESC`,
      [c.user_id, c.id],
    ),
    query(
      `SELECT s.exam_id, e.title AS exam_title, u.id AS student_id, u.email, u.name, s.score, s.total, s.duration_seconds, s.submitted_at
         FROM exam_submissions s
         JOIN exams e ON e.user_id = s.teacher_id AND e.id = s.exam_id
         JOIN users u ON u.id = s.student_id
        WHERE e.user_id = $1 AND e.class_id = $2 ORDER BY s.submitted_at DESC LIMIT 200`,
      [c.user_id, c.id],
    ),
  ]);
  const roster = Array.isArray(c.students) ? c.students : [];
  return {
    class: {
      teacherId: c.user_id,
      id: c.id,
      name: c.name,
      subject: c.subject,
      section: c.section,
      room: c.room,
      schedule: c.schedule,
      joinCode: c.join_code,
      createdAt: c.created_at.toISOString(),
      teacher: { id: c.user_id, email: c.teacher_email, name: c.teacher_name },
    },
    // The teacher's own list in the app (names and averages typed in), separate from accounts that joined with the code.
    roster: roster.filter((s) => s && typeof s === 'object').map((s) => ({ name: String(s.name ?? ''), average: Number.isFinite(s.average) ? s.average : null })),
    members: members.rows.map((m) => ({
      id: m.id,
      email: m.email,
      name: m.name,
      hasAvatar: m.has_avatar,
      submitted: m.submitted,
      joinedAt: m.joined_at.toISOString(),
    })),
    exams: exams.rows.map((e) => ({
      id: e.id,
      title: e.title,
      subject: e.subject,
      status: e.status,
      assigned: e.assigned,
      dueAt: e.due_at?.toISOString() ?? null,
      durationMinutes: e.duration_minutes,
      questions: e.questions,
      submissions: e.submissions,
      avgPercent: e.avg_percent,
      createdAt: e.created_at.toISOString(),
    })),
    submissions: submissions.rows.map((s) => ({
      examId: s.exam_id,
      examTitle: s.exam_title,
      student: { id: s.student_id, email: s.email, name: s.name },
      score: s.score,
      total: s.total,
      percent: percent(s.score, s.total),
      durationSeconds: s.duration_seconds,
      at: s.submitted_at.toISOString(),
    })),
  };
}

const target = (c, details) => ({ type: 'user', id: c.user_id, label: c.teacher_email, details: { class: c.name, classId: c.id, ...details } });

// POST /api/admin/classes/:teacherId/:id/join-code — a new code; the old one stops working, members stay.
export async function newJoinCode(req) {
  const c = await loadClass(req);
  const joinCode = await regenerateJoinCode(c.user_id, c.id);
  await audit(req, 'class.new_code', target(c));
  return { ok: true, joinCode };
}

// DELETE /api/admin/classes/:teacherId/:id/members/:studentId — takes a student out of the class.
export async function removeClassMember(req) {
  const c = await loadClass(req);
  const studentId = uuidParam(req.params.studentId);
  const { rows } = await query('SELECT email FROM users WHERE id = $1', [studentId]);
  await removeMember(c.user_id, c.id, studentId); // 404 when not a member
  await audit(req, 'class.remove_member', target(c, { student: rows[0]?.email ?? studentId }));
  return { ok: true };
}
