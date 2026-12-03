import { Router } from 'express';
import { query } from '../db.js';
import { limitsFor, TRIAL_PLAN } from '../plans.js';
import { audit } from './auth.js';
import { containsPattern, csvCell, pageOf, pageParams, PLAN_BUCKETS, planBucketSql, sendCsv, SIGN_IN, utcDay } from './common.js';

export const usageRouter = Router();


const RANGES = [7, 30, 90];
const rangeOf = (q) => (RANGES.includes(Number(q)) ? Number(q) : 30);
const quizLimit = (bucket) => limitsFor(bucket === 'trial' ? TRIAL_PLAN : bucket).aiQuizzesPerMonth;

// "Active" = opened the app that UTC day (user_activity). Tracking began when it was added,
// so `trackingSince` tells the panel how far back the numbers are meaningful.
const dayStr = (d) => d.toISOString().slice(0, 10);
const activeSince = (n) => `(SELECT count(DISTINCT a.user_id)::int FROM user_activity a JOIN users x ON x.id = a.user_id
                              WHERE x.role = $1 AND a.day >= $${n}::date)`;

// One row per UTC day from [first] to [last]: people who opened the app (and in the 7 days up to it), things they made, AI requests.
// Teachers "make" exams and lesson plans; students take tests.
async function dailySeries(role, first, last) {
  const made =
    role === 'student'
      ? `SELECT (t.created_at AT TIME ZONE 'UTC')::date AS day, count(*)::int AS n
           FROM quiz_attempts t JOIN users u ON u.id = t.user_id
          WHERE u.role = $3 AND t.created_at >= $1::date GROUP BY 1`
      : `SELECT (t.day AT TIME ZONE 'UTC')::date AS day, count(*)::int AS n FROM (
             SELECT e.created_at AS day FROM exams e JOIN users u ON u.id = e.user_id WHERE u.role = $3 AND e.created_at >= $1::date
             UNION ALL
             SELECT p.created_at FROM lesson_plans p JOIN users u ON u.id = p.user_id WHERE u.role = $3 AND p.created_at >= $1::date
           ) t GROUP BY 1`;
  const { rows } = await query(
    `WITH days AS (SELECT d::date AS day FROM generate_series($1::date, $2::date, interval '1 day') d),
          act AS (SELECT a.day, count(*)::int AS n FROM user_activity a JOIN users u ON u.id = a.user_id
                   WHERE u.role = $3 AND a.day >= $1::date GROUP BY a.day),
          week AS (SELECT days.day, (SELECT count(DISTINCT a.user_id) FROM user_activity a JOIN users u ON u.id = a.user_id
                                      WHERE u.role = $3 AND a.day BETWEEN days.day - 6 AND days.day)::int AS n FROM days),
          made AS (${made}),
          ai AS (SELECT (e.created_at AT TIME ZONE 'UTC')::date AS day, count(*)::int AS n
                   FROM ai_usage_events e JOIN users u ON u.id = e.user_id
                  WHERE u.role = $3 AND e.kind IN ('quiz','chat') AND NOT e.released AND e.created_at >= $1::date GROUP BY 1)
     SELECT to_char(days.day, 'YYYY-MM-DD') AS day, COALESCE(act.n, 0) AS active, week.n AS week, COALESCE(made.n, 0) AS made, COALESCE(ai.n, 0) AS ai
       FROM days JOIN week ON week.day = days.day LEFT JOIN act ON act.day = days.day LEFT JOIN made ON made.day = days.day LEFT JOIN ai ON ai.day = days.day
      ORDER BY days.day`,
    [first, last, role],
  );
  return rows;
}

// GET /api/admin/usage/overview?days=7|30|90 — students vs teachers: who is active, how much they use.
usageRouter.get('/usage/overview', async (req, res) => {
  const days = rangeOf(req.query.days);
  const from = utcDay(days - 1);
  const dayAgo = (n) => utcDay(n - 1);

  const perRole = async (role) => {
    const [people, active, ai, content] = await Promise.all([
      query(
        `SELECT count(*)::int AS total, count(*) FILTER (WHERE created_at >= $2)::int AS joined
           FROM users WHERE role = $1`,
        [role, from],
      ),
      query(
        `SELECT ${activeSince(2)} AS today, ${activeSince(3)} AS week, ${activeSince(4)} AS month`,
        [role, dayStr(dayAgo(1)), dayStr(dayAgo(7)), dayStr(dayAgo(30))],
      ),
      query(
        `SELECT count(*) FILTER (WHERE e.kind = 'quiz' AND NOT e.released)::int AS quiz,
                count(*) FILTER (WHERE e.kind = 'chat')::int AS chat,
                count(*) FILTER (WHERE e.kind = 'chat_error')::int AS errors,
                COALESCE(sum(COALESCE(e.prompt_tokens, 0) + COALESCE(e.completion_tokens, 0)), 0)::bigint AS tokens,
                count(DISTINCT e.user_id) FILTER (WHERE e.kind IN ('quiz','chat'))::int AS users
           FROM ai_usage_events e JOIN users u ON u.id = e.user_id
          WHERE u.role = $1 AND e.created_at >= $2`,
        [role, from],
      ),
      role === 'student'
        ? query(
            `SELECT (SELECT count(*)::int FROM library_docs d JOIN users u ON u.id = d.user_id WHERE u.role = 'student' AND d.created_at >= $1) AS docs,
                    (SELECT count(*)::int FROM flashcards d JOIN users u ON u.id = d.user_id WHERE u.role = 'student' AND d.created_at >= $1) AS flashcards,
                    (SELECT count(*)::int FROM quiz_attempts d JOIN users u ON u.id = d.user_id WHERE u.role = 'student' AND d.created_at >= $1) AS attempts,
                    (SELECT count(*)::int FROM saved_quizzes d JOIN users u ON u.id = d.user_id WHERE u.role = 'student' AND d.created_at >= $1) AS quizzes,
                    (SELECT count(*)::int FROM chat_messages d JOIN users u ON u.id = d.user_id WHERE u.role = 'student' AND d.from_user AND d.created_at >= $1) AS questions`,
            [from],
          )
        : query(
            `SELECT (SELECT count(*)::int FROM classes d JOIN users u ON u.id = d.user_id WHERE u.role = 'teacher' AND d.created_at >= $1) AS classes,
                    (SELECT count(*)::int FROM exams d JOIN users u ON u.id = d.user_id WHERE u.role = 'teacher' AND d.created_at >= $1) AS exams,
                    (SELECT count(*)::int FROM lesson_plans d JOIN users u ON u.id = d.user_id WHERE u.role = 'teacher' AND d.created_at >= $1) AS lesson_plans,
                    (SELECT count(*)::int FROM class_members d JOIN users u ON u.id = d.teacher_id WHERE u.role = 'teacher' AND d.joined_at >= $1) AS enrolments`,
            [from],
          ),
    ]);
    const a = ai.rows[0];
    const daily = await dailySeries(role, dayStr(utcDay(days * 2 - 1)), dayStr(utcDay(0)));
    return {
      series: daily,
      total: people.rows[0].total,
      joined: people.rows[0].joined,
      active: { day: active.rows[0].today, week: active.rows[0].week, month: active.rows[0].month },
      ai: { quiz: a.quiz, chat: a.chat, errors: a.errors, tokens: Number(a.tokens), users: a.users },
      content: content.rows[0],
    };
  };

  const [students, teachers, series, since] = await Promise.all([
    perRole('student'),
    perRole('teacher'),
    query(
      `SELECT to_char(d::date, 'YYYY-MM-DD') AS day,
              (SELECT count(*)::int FROM user_activity a JOIN users u ON u.id = a.user_id WHERE a.day = d::date AND u.role = 'student') AS students,
              (SELECT count(*)::int FROM user_activity a JOIN users u ON u.id = a.user_id WHERE a.day = d::date AND u.role = 'teacher') AS teachers
         FROM generate_series($1::date, $1::date + ($2::int - 1), interval '1 day') d ORDER BY d`,
      [dayStr(from), days],
    ),
    query('SELECT to_char(min(day), \'YYYY-MM-DD\') AS day FROM user_activity'),
  ]);

  res.json({
    days,
    trackingSince: since.rows[0].day,
    students,
    teachers,
    activeByDay: series.rows,
  });
});

const SORTS = {
  active: 'last_active_at DESC NULLS LAST, u.email',
  days: 'active_days DESC, last_active_at DESC NULLS LAST, u.email',
  ai: 'ai_total DESC, u.email',
  tokens: 'tokens DESC, u.email',
  content: 'content_total DESC, u.email',
  created: 'u.created_at DESC',
};

// GET /api/admin/usage/users?role=student|teacher&range=&sort=&q=&page=
// One row per account with what they did in the range (activity, AI) and what they have made (totals).
async function loadUsage(req, paging) {
  const role = req.query.role === 'teacher' ? 'teacher' : 'student';
  const days = rangeOf(req.query.days);
  const params = [role, utcDay(days - 1), dayStr(utcDay(days - 1))];
  const where = ['u.role = $1'];
  if (typeof req.query.q === 'string' && req.query.q.trim()) {
    params.push(containsPattern(req.query.q));
    where.push(`(u.email ILIKE $${params.length} OR u.name ILIKE $${params.length})`);
  }
  const { plan, signin, activity } = req.query;
  if (PLAN_BUCKETS.includes(plan)) {
    params.push(plan);
    where.push(`${planBucketSql()} = $${params.length}`);
  }
  if (Object.hasOwn(SIGN_IN, signin)) where.push(SIGN_IN[signin]);
  // "active" = opened the app on at least one day of the chosen range ($3 is its first day)
  const opened = `EXISTS (SELECT 1 FROM user_activity a WHERE a.user_id = u.id AND a.day >= $3::date)`;
  if (activity === 'active') where.push(opened);
  else if (activity === 'inactive') where.push(`NOT ${opened}`);
  params.push(paging.size, paging.offset);

  const contentSql =
    role === 'student'
      ? `(SELECT count(*) FROM library_docs WHERE user_id = u.id) AS docs,
         (SELECT count(*) FROM flashcards WHERE user_id = u.id) AS flashcards,
         (SELECT count(*) FROM quiz_attempts WHERE user_id = u.id) AS attempts,
         (SELECT count(*) FROM saved_quizzes WHERE user_id = u.id) AS quizzes,
         (SELECT count(*) FROM chat_messages WHERE user_id = u.id AND from_user) AS questions,
         0::bigint AS classes, 0::bigint AS exams, 0::bigint AS lesson_plans, 0::bigint AS pupils`
      : `0::bigint AS docs, 0::bigint AS flashcards, 0::bigint AS attempts, 0::bigint AS quizzes, 0::bigint AS questions,
         (SELECT count(*) FROM classes WHERE user_id = u.id) AS classes,
         (SELECT count(*) FROM exams WHERE user_id = u.id) AS exams,
         (SELECT count(*) FROM lesson_plans WHERE user_id = u.id) AS lesson_plans,
         (SELECT count(*) FROM class_members WHERE teacher_id = u.id) AS pupils`;

  const { rows } = await query(
    `WITH base AS (
       SELECT u.id, u.email, u.name, u.ai_blocked, u.created_at, ${planBucketSql()} AS plan,
              GREATEST((SELECT max(last_seen_at) FROM user_activity WHERE user_id = u.id),
                       (SELECT max(last_used_at) FROM refresh_tokens WHERE user_id = u.id)) AS last_active_at,
              (SELECT count(*) FROM user_activity WHERE user_id = u.id AND day >= $3::date)::int AS active_days,
              COALESCE((SELECT count(*) FROM ai_usage_events WHERE user_id = u.id AND kind = 'quiz' AND NOT released AND created_at >= $2), 0)::int AS quiz,
              COALESCE((SELECT count(*) FROM ai_usage_events WHERE user_id = u.id AND kind = 'chat' AND created_at >= $2), 0)::int AS chat,
              COALESCE((SELECT sum(COALESCE(prompt_tokens, 0) + COALESCE(completion_tokens, 0)) FROM ai_usage_events WHERE user_id = u.id AND created_at >= $2), 0)::bigint AS tokens,
              ${contentSql}
         FROM users u LEFT JOIN subscriptions s ON s.user_id = u.id
        WHERE ${where.join(' AND ')}
     )
     SELECT u.*, quiz + chat AS ai_total, (docs + flashcards + attempts + quizzes + questions + classes + exams + lesson_plans + pupils) AS content_total,
            count(*) OVER ()::int AS total
       FROM base u
      ORDER BY ${SORTS[req.query.sort] ?? SORTS.active}
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );

  return {
    role,
    days,
    total: rows[0]?.total ?? 0,
    items: rows.map((r) => ({
      id: r.id,
      email: r.email,
      name: r.name,
      plan: r.plan,
      aiBlocked: r.ai_blocked,
      createdAt: r.created_at.toISOString(),
      lastActiveAt: r.last_active_at?.toISOString() ?? null,
      activeDays: r.active_days,
      ai: { quiz: r.quiz, quizLimit: quizLimit(r.plan), chat: r.chat, tokens: Number(r.tokens) },
      content:
        role === 'student'
          ? { docs: Number(r.docs), flashcards: Number(r.flashcards), attempts: Number(r.attempts), quizzes: Number(r.quizzes), questions: Number(r.questions) }
          : { classes: Number(r.classes), exams: Number(r.exams), lessonPlans: Number(r.lesson_plans), pupils: Number(r.pupils) },
    })),
  };
}

usageRouter.get('/usage/users', async (req, res) => {
  const paging = pageParams(req.query);
  const { items, total, role, days } = await loadUsage(req, paging);
  res.json({ role, days, ...pageOf(items, total, paging) });
});

const EXPORT_LIMIT = 5000;

// GET /api/admin/usage/export?<same filters as the list> — one CSV row per person for the chosen range, audited.
usageRouter.get('/usage/export', async (req, res) => {
  const { items, role, days } = await loadUsage(req, { page: 1, size: EXPORT_LIMIT, offset: 0 });
  const student = role === 'student';
  const header = ['name', 'email', 'plan', 'joined', 'last_active', `days_active_of_${days}`, 'ai_quizzes', 'ai_chat', 'ai_tokens'];
  header.push(...(student ? ['docs', 'flashcards', 'test_attempts', 'saved_quizzes', 'chat_questions'] : ['classes', 'exams', 'lesson_plans', 'pupils']));
  const lines = [header.join(',')];
  for (const r of items) {
    const c = r.content;
    const content = student ? [c.docs, c.flashcards, c.attempts, c.quizzes, c.questions] : [c.classes, c.exams, c.lessonPlans, c.pupils];
    lines.push([r.name, r.email, r.plan, r.createdAt, r.lastActiveAt ?? '', r.activeDays, r.ai.quiz, r.ai.chat, r.ai.tokens, ...content].map(csvCell).join(','));
  }
  await audit(req, 'usage.export', { type: 'usage', label: `${items.length} ${role}s`, details: { count: items.length, role, days } });
  sendCsv(res, `studybuddy-usage-${role}s-${days}d`, lines);
});
