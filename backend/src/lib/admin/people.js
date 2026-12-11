import { query } from '../db.js';
import { containsPattern, pageOf, pageParams, planBucketSql, planBuckets } from './common.js';

/**
 * Role views of the user base: GET /students and GET /teachers (plus a /summary for each) with the numbers
 * that matter for that role. Everything is read-only; changing an account happens through /users/:id.
 */

const LAST_ACTIVE_SQL = `GREATEST((SELECT max(r.last_used_at) FROM refresh_tokens r WHERE r.user_id = u.id),
                     (SELECT max(a.last_seen_at) FROM user_activity a WHERE a.user_id = u.id))`;
const ACTIVE_WEEK_SQL = `(EXISTS (SELECT 1 FROM user_activity a WHERE a.user_id = u.id AND a.day >= (now() AT TIME ZONE 'utc')::date - 6)
                          OR EXISTS (SELECT 1 FROM refresh_tokens r WHERE r.user_id = u.id AND r.last_used_at >= now() - interval '7 days'))`;

/**
 * Marks earned on a question set's checked answers, as a whole percent (null until something was checked).
 * `evaluation` maps question id → { marks, max }; anything that is not a number is skipped.
 */
export const setPercentSql = (q = 'q') => `(SELECT CASE WHEN sum(m.max) > 0 THEN round(100 * sum(m.marks) / sum(m.max))::int END
    FROM jsonb_each(CASE WHEN jsonb_typeof(${q}.evaluation) = 'object' THEN ${q}.evaluation ELSE '{}'::jsonb END) e(k, v),
         LATERAL (SELECT CASE WHEN jsonb_typeof(v->'marks') = 'number' THEN (v->>'marks')::numeric END AS marks,
                         CASE WHEN jsonb_typeof(v->'max') = 'number' THEN (v->>'max')::numeric END AS max) m
   WHERE jsonb_typeof(v) = 'object' AND m.marks IS NOT NULL AND m.max IS NOT NULL)`;

/**
 * Share of questions answered correctly in one attempt (0–100), NULL for an attempt with no questions.
 * Raw percentage: negative marking is not applied, so it reads the same for practice and tests.
 * @param {string} t alias of quiz_attempts
 */
const attemptPercentSql = (t = 't') => `(CASE WHEN jsonb_array_length(${t}.questions) = 0 THEN NULL ELSE
  100.0 * (SELECT count(*) FROM jsonb_array_elements(${t}.questions) WITH ORDINALITY q(v, n)
            WHERE ${t}.answers -> (n::int - 1) = q.v -> 'correct') / jsonb_array_length(${t}.questions) END)`;

const person = (r) => ({
  id: r.id,
  email: r.email,
  name: r.name,
  plan: r.plan,
  emailVerified: r.email_verified,
  suspended: Boolean(r.suspended_at),
  aiBlocked: r.ai_blocked,
  hasAvatar: r.has_avatar,
  createdAt: r.created_at.toISOString(),
  lastActiveAt: r.last_active_at?.toISOString() ?? null,
});

const BASE_COLUMNS = `u.id, u.email, u.name, u.email_verified, u.suspended_at, u.ai_blocked, u.created_at,
       u.avatar_updated_at IS NOT NULL AS has_avatar, ${planBucketSql()} AS plan, ${LAST_ACTIVE_SQL} AS last_active_at`;

// Same status / plan filters as the account list used to have, so "needs a look" counts can be opened from here.
const STATUS_WHERE = {
  active: 'u.suspended_at IS NULL AND u.email_verified',
  unverified: 'NOT u.email_verified',
  suspended: 'u.suspended_at IS NOT NULL',
  ai_blocked: 'u.ai_blocked',
};

/** A YYYY-MM-DD string that is a real calendar date, else null (a bad value is ignored, not an error). */
function isoDay(v) {
  if (typeof v !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return null;
  const d = new Date(`${v}T00:00:00Z`);
  return Number.isNaN(d.getTime()) || d.toISOString().slice(0, 10) !== v ? null : v;
}

function searchWhere(role, { q, status, plan, from, to } = {}) {
  const params = [role];
  let where = 'u.role = $1';
  if (typeof q === 'string' && q.trim()) {
    params.push(containsPattern(q));
    where += ` AND (u.email ILIKE $${params.length} OR u.name ILIKE $${params.length})`;
  }
  if (Object.hasOwn(STATUS_WHERE, status)) where += ` AND ${STATUS_WHERE[status]}`;
  if (planBuckets().includes(plan)) {
    params.push(plan);
    where += ` AND ${planBucketSql()} = $${params.length}`;
  }
  // joined between two days, both ends included (UTC days)
  for (const [day, op] of [[isoDay(from), '>='], [isoDay(to), '<=']]) {
    if (!day) continue;
    params.push(day);
    where += ` AND (u.created_at AT TIME ZONE 'utc')::date ${op} $${params.length}::date`;
  }
  return { where, params };
}

async function listPeople(req, { role, columns, sorts, fallbackSort, map }) {
  const { where, params } = searchWhere(role, req.query);
  const paging = pageParams(req.query);
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT ${BASE_COLUMNS}, ${columns}, count(*) OVER ()::int AS total
       FROM users u LEFT JOIN subscriptions s ON s.user_id = u.id
      WHERE ${where}
      ORDER BY ${sorts[req.query.sort] ?? sorts[fallbackSort]}, u.id
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return pageOf(rows.map((r) => ({ ...person(r), ...map(r) })), rows[0]?.total ?? 0, paging);
}

// ───────── Students ─────────

const STUDENT_SORTS = {
  active: 'last_active_at DESC NULLS LAST',
  created: 'u.created_at DESC',
  name: 'lower(u.name) ASC',
  attempts: 'attempts DESC, last_active_at DESC NULLS LAST',
  score: 'avg_percent DESC NULLS LAST, attempts DESC',
};

// GET /api/admin/students/summary — headline numbers for the Students page.
export async function studentsSummary(req) {
  const [people, attempts] = await Promise.all([
    query(
      `SELECT count(*)::int AS total,
              count(*) FILTER (WHERE ${ACTIVE_WEEK_SQL})::int AS "activeWeek",
              count(*) FILTER (WHERE u.created_at >= now() - interval '7 days')::int AS "newWeek",
              count(*) FILTER (WHERE EXISTS (SELECT 1 FROM class_members m WHERE m.student_id = u.id))::int AS "inClass"
         FROM users u WHERE u.role = 'student'`,
    ),
    query(
      `SELECT count(*)::int AS attempts, round(avg(pct))::int AS "avgPercent"
         FROM (SELECT ${attemptPercentSql('t')} AS pct
                 FROM quiz_attempts t JOIN users u ON u.id = t.user_id WHERE u.role = 'student') x`,
    ),
  ]);
  return { ...people.rows[0], ...attempts.rows[0] };
}

// GET /api/admin/students?q=&status=&plan=&from=&to=&sort=&page=&pageSize=
export async function listStudents(req) {
  return listPeople(req, {
    role: 'student',
    sorts: STUDENT_SORTS,
    fallbackSort: 'active',
    columns: `(SELECT count(*)::int FROM quiz_attempts t WHERE t.user_id = u.id) AS attempts,
     (SELECT round(avg(x.pct))::int FROM (SELECT ${attemptPercentSql('t')} AS pct FROM quiz_attempts t WHERE t.user_id = u.id) x) AS avg_percent,
     (SELECT count(*)::int FROM library_docs d WHERE d.user_id = u.id) AS docs,
     (SELECT count(*)::int FROM flashcards f WHERE f.user_id = u.id) AS flashcards,
     (SELECT count(*)::int FROM class_members m WHERE m.student_id = u.id) AS classes`,
    map: (r) => ({ attempts: r.attempts, avgPercent: r.avg_percent, docs: r.docs, flashcards: r.flashcards, classes: r.classes }),
  });
}

// ───────── Teachers ─────────

const TEACHER_SORTS = {
  active: 'last_active_at DESC NULLS LAST',
  created: 'u.created_at DESC',
  name: 'lower(u.name) ASC',
  students: 'students DESC, classes DESC',
  classes: 'classes DESC, students DESC',
};

// GET /api/admin/teachers/summary
export async function teachersSummary(req) {
  const [people, work] = await Promise.all([
    query(
      `SELECT count(*)::int AS total,
              count(*) FILTER (WHERE ${ACTIVE_WEEK_SQL})::int AS "activeWeek",
              count(*) FILTER (WHERE u.created_at >= now() - interval '7 days')::int AS "newWeek",
              count(*) FILTER (WHERE EXISTS (SELECT 1 FROM classes c WHERE c.user_id = u.id))::int AS "withClasses"
         FROM users u WHERE u.role = 'teacher'`,
    ),
    query(
      `SELECT (SELECT count(*)::int FROM classes c JOIN users u ON u.id = c.user_id WHERE u.role = 'teacher') AS classes,
              (SELECT count(*)::int FROM class_members m JOIN users u ON u.id = m.teacher_id WHERE u.role = 'teacher') AS students,
              (SELECT count(*)::int FROM exams e JOIN users u ON u.id = e.user_id WHERE u.role = 'teacher') AS exams`,
    ),
  ]);
  return { ...people.rows[0], ...work.rows[0] };
}

// GET /api/admin/teachers?q=&sort=&page=&pageSize=
export async function listTeachers(req) {
  return listPeople(req, {
    role: 'teacher',
    sorts: TEACHER_SORTS,
    fallbackSort: 'active',
    columns: `(SELECT count(*)::int FROM classes c WHERE c.user_id = u.id) AS classes,
     (SELECT count(*)::int FROM class_members m WHERE m.teacher_id = u.id) AS students,
     (SELECT count(*)::int FROM exams e WHERE e.user_id = u.id) AS exams,
     (SELECT count(*)::int FROM lesson_plans l WHERE l.user_id = u.id) AS lessons`,
    map: (r) => ({ classes: r.classes, students: r.students, exams: r.exams, lessons: r.lessons }),
  });
}

// ───────── One account (used by the user page and side panel) ─────────

/** Role-specific details for GET /users/:id. */
export async function learningOf(user) {
  if (user.role === 'teacher') {
    const [classes, totals, papers] = await Promise.all([
      query(
        `SELECT c.id, c.name, c.subject, c.section, c.join_code, c.created_at,
                (SELECT count(*)::int FROM class_members m WHERE m.teacher_id = c.user_id AND m.class_id = c.id) AS students
           FROM classes c WHERE c.user_id = $1 ORDER BY c.created_at DESC LIMIT 20`,
        [user.id],
      ),
      query(
        `SELECT (SELECT count(*)::int FROM exams WHERE user_id = $1) AS exams,
                (SELECT count(*)::int FROM exams WHERE user_id = $1 AND status = 'published') AS published,
                (SELECT count(*)::int FROM lesson_plans WHERE user_id = $1) AS lessons,
                (SELECT count(*)::int FROM question_papers WHERE user_id = $1) AS papers,
                (SELECT count(*)::int FROM bank_questions WHERE user_id = $1) AS bank`,
        [user.id],
      ),
      query(
        `SELECT id, title, subject, status, jsonb_array_length(items)::int AS questions, created_at
           FROM question_papers WHERE user_id = $1 ORDER BY created_at DESC LIMIT 5`,
        [user.id],
      ),
    ]);
    return {
      kind: 'teacher',
      ...totals.rows[0],
      classes: classes.rows.map((c) => ({
        id: c.id,
        name: c.name,
        subject: c.subject,
        section: c.section,
        joinCode: c.join_code,
        students: c.students,
        createdAt: c.created_at.toISOString(),
      })),
      recentPapers: papers.rows.map((p) => ({
        id: p.id,
        title: p.title,
        subject: p.subject,
        status: p.status,
        questions: p.questions,
        at: p.created_at.toISOString(),
      })),
    };
  }
  const [attempts, summary, classes, sets, sessions] = await Promise.all([
    query(
      `SELECT t.id, t.title, t.kind, jsonb_array_length(t.questions)::int AS questions, round(${attemptPercentSql('t')})::int AS percent, t.created_at
         FROM quiz_attempts t WHERE t.user_id = $1 ORDER BY t.created_at DESC LIMIT 5`,
      [user.id],
    ),
    query(
      `SELECT count(*)::int AS attempts, round(avg(pct))::int AS "avgPercent", round(max(pct))::int AS "bestPercent"
         FROM (SELECT ${attemptPercentSql('t')} AS pct FROM quiz_attempts t WHERE t.user_id = $1) x`,
      [user.id],
    ),
    query(
      `SELECT c.name, c.subject, t.name AS teacher_name, t.email AS teacher_email, m.joined_at
         FROM class_members m
         JOIN classes c ON c.user_id = m.teacher_id AND c.id = m.class_id
         JOIN users t ON t.id = m.teacher_id
        WHERE m.student_id = $1 ORDER BY m.joined_at DESC LIMIT 20`,
      [user.id],
    ),
    query(
      `SELECT q.id, q.title, q.subject, q.mode, q.submitted_at, q.created_at, jsonb_array_length(q.items)::int AS questions,
              ${setPercentSql('q')} AS percent, count(*) OVER ()::int AS total
         FROM question_sets q WHERE q.user_id = $1 ORDER BY q.created_at DESC LIMIT 5`,
      [user.id],
    ),
    query('SELECT count(*)::int AS n FROM study_sessions WHERE user_id = $1', [user.id]),
  ]);
  return {
    kind: 'student',
    ...summary.rows[0],
    subjects: user.subjects ?? [],
    questionSets: sets.rows[0]?.total ?? 0,
    studySessions: sessions.rows[0].n,
    recentSets: sets.rows.map((q) => ({
      id: q.id,
      title: q.title,
      subject: q.subject,
      mode: q.mode,
      questions: q.questions,
      percent: q.percent,
      submittedAt: q.submitted_at?.toISOString() ?? null,
      at: q.created_at.toISOString(),
    })),
    recent: attempts.rows.map((a) => ({
      id: a.id,
      title: a.title,
      type: a.kind,
      questions: a.questions,
      percent: a.percent,
      at: a.created_at.toISOString(),
    })),
    classes: classes.rows.map((c) => ({
      name: c.name,
      subject: c.subject,
      teacher: c.teacher_name || c.teacher_email,
      joinedAt: c.joined_at.toISOString(),
    })),
  };
}
