import { query } from '../db.js';
import { maintenanceStatus } from '../maintenance.js';
import { monthlyUsdForProduct, PAID_PLAN_IDS, PLANS } from '../plans.js';
import { getAiConfig } from '../settings.js';
import { monthStartUtc, planBucketSql, utcDay } from './common.js';
import { revenueSnapshot } from './revenue.js';
import { getSecuritySettings } from './security.js';

export const RANGES = [7, 30, 90];
const rangeOf = (q) => (RANGES.includes(Number(q)) ? Number(q) : 30);

/** One row per UTC day for [days] days starting at [from], zero-filled. In `selectSql`, `d` is the day's start and `e` its end (capped at now). */
async function perDay(selectSql, from, days) {
  const { rows } = await query(
    `SELECT to_char(d AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS day, ${selectSql}
       FROM generate_series($1::timestamptz, $1::timestamptz + ($2::int - 1) * interval '1 day', interval '1 day') d,
            LATERAL (SELECT LEAST(d + interval '1 day', now()) AS e) bounds
      ORDER BY d`,
    [from, days],
  );
  return rows;
}

/** Feedback inbox counts and the newest unanswered messages (new first). */
async function feedbackSummary() {
  const [counts, latest] = await Promise.all([
    query(
      `SELECT count(*)::int AS total,
              count(*) FILTER (WHERE status = 'new')::int AS new,
              count(*) FILTER (WHERE status = 'read')::int AS read,
              count(*) FILTER (WHERE status = 'resolved')::int AS resolved,
              count(*) FILTER (WHERE category = 'bug' AND status <> 'resolved')::int AS "openBugs"
         FROM feedback`,
    ),
    query(
      `SELECT id, name, email, category, status, left(message, 160) AS message, created_at FROM feedback
        WHERE status <> 'resolved' ORDER BY (status = 'new') DESC, created_at DESC, id LIMIT 3`,
    ),
  ]);
  return {
    ...counts.rows[0],
    latest: latest.rows.map((r) => ({
      id: r.id,
      name: r.name || r.email?.split('@')[0] || 'Deleted account',
      category: r.category,
      status: r.status,
      message: r.message,
      at: r.created_at.toISOString(),
    })),
  };
}

/** What is waiting to go out, and what went out last. */
async function announcementSummary() {
  const [next, last] = await Promise.all([
    query(
      `SELECT count(*) OVER ()::int AS n,
              count(*) FILTER (WHERE scheduled_at < now() - interval '5 minutes') OVER ()::int AS overdue,
              id, title, scheduled_at FROM admin_announcements
        WHERE status = 'scheduled' ORDER BY scheduled_at, id LIMIT 1`,
    ),
    query(
      `SELECT id, title, recipients, COALESCE(sent_at, created_at) AS at FROM admin_announcements
        WHERE status = 'sent' ORDER BY COALESCE(sent_at, created_at) DESC, id DESC LIMIT 1`,
    ),
  ]);
  const n = next.rows[0];
  const l = last.rows[0];
  return {
    scheduled: n?.n ?? 0,
    // Past their time by more than a few minutes: nothing has run the sender (no traffic and no cron).
    overdue: n?.overdue ?? 0,
    next: n ? { id: String(n.id), title: n.title, at: n.scheduled_at.toISOString() } : null,
    lastSent: l ? { id: String(l.id), title: l.title, recipients: l.recipients, at: l.at.toISOString() } : null,
  };
}

/** Panel safety (admins, 2FA, allowlist) and housekeeping (jobs, cron, leftover test accounts). */
async function systemSummary() {
  const [admins, security, jobs, test, errors] = await Promise.all([
    query(
      `SELECT count(*) FILTER (WHERE NOT disabled)::int AS active,
              count(*) FILTER (WHERE NOT disabled AND totp_enabled_at IS NOT NULL)::int AS "twoFactor",
              count(*) FILTER (WHERE NOT disabled AND locked_until > now())::int AS locked
         FROM admins`,
    ),
    getSecuritySettings(),
    maintenanceStatus(),
    query("SELECT count(*)::int AS n FROM users WHERE lower(email) LIKE '%@studybuddy.test'"),
    // App errors page: distinct unresolved messages, and reports in the last 24 hours.
    query(
      `SELECT count(DISTINCT md5(message)) FILTER (WHERE resolved_at IS NULL)::int AS open,
              count(*) FILTER (WHERE created_at >= now() - interval '24 hours')::int AS day
         FROM client_errors`,
    ),
  ]);
  const runs = Object.values(jobs).map((j) => j.lastRunAt).filter(Boolean).sort();
  return {
    admins: admins.rows[0],
    requireTwoFactor: security.requireTwoFactor,
    allowlist: security.ipAllowlist.length + security.envAllowlist.length,
    lastMaintenanceAt: runs.at(-1) ?? null,
    // Jobs whose last run threw (the Maintenance page shows the error).
    failedJobs: Object.entries(jobs).filter(([, j]) => j.lastResult?.ok === false).map(([job]) => job),
    cron: Boolean(process.env.CRON_SECRET),
    testAccounts: test.rows[0].n,
    appErrors: { open: errors.rows[0].open, day: errors.rows[0].day },
  };
}

// GET /api/admin/stats?days=7|30|90 — everything the dashboard shows, in one round trip.
// Totals ("right now") ignore the range; the daily series and the "in range" counts follow it.
export async function dashboardStats(req) {
  const days = rangeOf(req.query?.days);
  const now = new Date();
  const today = utcDay(0, now);
  const from = utcDay(days - 1, now);
  const prevFrom = utcDay(days * 2 - 1, now);
  const month = monthStartUtc(now);

  const [users, active, plans, paid, ai, daily, content, recent, aiCfg, money, feedback, announcements, system] = await Promise.all([
    query(
      `SELECT count(*)::int AS total,
              count(*) FILTER (WHERE role = 'student')::int AS students,
              count(*) FILTER (WHERE role = 'teacher')::int AS teachers,
              count(*) FILTER (WHERE NOT email_verified)::int AS unverified,
              count(*) FILTER (WHERE suspended_at IS NOT NULL)::int AS suspended,
              count(*) FILTER (WHERE ai_blocked)::int AS ai_blocked,
              count(*) FILTER (WHERE created_at >= $1)::int AS today,
              count(*) FILTER (WHERE created_at >= now() - interval '7 days')::int AS week,
              count(*) FILTER (WHERE created_at >= $2)::int AS in_range,
              count(*) FILTER (WHERE created_at >= $3 AND created_at < $2)::int AS prev_range
         FROM users`,
      [today, from, prevFrom],
    ),
    // user_activity gets a row per person per UTC day they used the app (written on every signed-in request, 5-min throttle).
    query(
      `SELECT count(DISTINCT user_id) FILTER (WHERE last_seen_at > now() - interval '24 hours')::int AS day,
              count(DISTINCT user_id) FILTER (WHERE day > (now() AT TIME ZONE 'UTC')::date - 7)::int AS week,
              count(DISTINCT user_id) FILTER (WHERE day >= $1::date)::int AS in_range
         FROM user_activity WHERE day >= LEAST($1::date, (now() AT TIME ZONE 'UTC')::date - 7)`,
      [from.toISOString().slice(0, 10)],
    ),
    query(
      `SELECT ${planBucketSql()} AS bucket, count(*)::int AS n
         FROM users u LEFT JOIN subscriptions s ON s.user_id = u.id GROUP BY 1`,
    ),
    // Every paid plan right now, split into people who pay (App Store / card) and admin grants (free, earn nothing).
    query(
      `SELECT plan, product_id, COALESCE(environment, '') = 'admin' AS granted, count(*)::int AS n FROM subscriptions
        WHERE plan IS NOT NULL AND status IN ('active','grace') AND access_until > now()
        GROUP BY plan, product_id, granted`,
    ),
    query(
      `SELECT count(*) FILTER (WHERE kind IN ('quiz','set') AND NOT released AND created_at >= $1)::int AS quiz_today,
              count(*) FILTER (WHERE kind = 'chat' AND created_at >= $1)::int AS chat_today,
              count(*) FILTER (WHERE kind IN ('quiz','set') AND NOT released AND created_at >= $2)::int AS quiz_month,
              count(*) FILTER (WHERE kind = 'chat' AND created_at >= $2)::int AS chat_month
         FROM ai_usage_events WHERE created_at >= LEAST($1::timestamptz, $2::timestamptz)`,
      [today, month],
    ),
    perDay(
      `(SELECT count(*)::int FROM users u WHERE u.created_at >= d AND u.created_at < d + interval '24 hours') AS signups,
       (SELECT count(*)::int FROM users u WHERE u.created_at < e) AS users,
       (SELECT count(*)::int FROM user_activity a WHERE a.day = (d AT TIME ZONE 'UTC')::date) AS active,
       (SELECT count(*)::int FROM subscriptions s
         WHERE s.plan IS NOT NULL AND s.period_started_at < e AND s.access_until > e) AS paid,
       (SELECT count(*)::int FROM ai_usage_events x
         WHERE x.kind IN ('quiz','set') AND NOT x.released AND x.created_at >= d AND x.created_at < d + interval '24 hours') AS quiz,
       (SELECT count(*)::int FROM ai_usage_events x
         WHERE x.kind = 'chat' AND x.created_at >= d AND x.created_at < d + interval '24 hours') AS chat`,
      from,
      days,
    ),
    query(
      `SELECT (SELECT count(*)::int FROM library_docs) AS docs,
              (SELECT count(*)::int FROM saved_quizzes) AS quizzes,
              (SELECT count(*)::int FROM quiz_attempts) AS attempts,
              (SELECT count(*)::int FROM flashcards) AS flashcards,
              (SELECT count(*)::int FROM classes) AS classes,
              (SELECT count(*)::int FROM question_sets) AS "questionSets",
              (SELECT count(*)::int FROM question_papers) AS "questionPapers",
              (SELECT count(*)::int FROM bank_questions) AS "bankQuestions",
              (SELECT count(*)::int FROM exams) AS exams,
              (SELECT count(*)::int FROM exam_submissions) AS "examSubmissions",
              (SELECT count(*)::int FROM study_sessions) AS "studySessions",
              (SELECT count(*)::int FROM doc_scans) AS "scanPages"`,
    ),
    // Changes only: sign-ins and sign-outs stay in the audit log's own tab.
    query(
      `SELECT id, admin_email, action, target_type, target_id, target_label, details, created_at
         FROM admin_audit_log WHERE action NOT IN ('admin.login', 'admin.logout')
        ORDER BY created_at DESC, id DESC LIMIT 6`,
    ),
    getAiConfig(),
    revenueSnapshot(from),
    feedbackSummary(),
    announcementSummary(),
    systemSummary(),
  ]);

  const bucket = Object.fromEntries(plans.rows.map((r) => [r.bucket, r.n]));
  const billed = {};
  let paying = 0;
  let granted = 0;
  let mrr = 0;
  for (const r of paid.rows) {
    if (r.granted) {
      granted += r.n;
      continue;
    }
    paying += r.n;
    billed[r.plan] = (billed[r.plan] ?? 0) + r.n;
    // Yearly products count as a twelfth of their price each month; no product id means the monthly list price.
    mrr += r.n * (r.product_id ? monthlyUsdForProduct(r.product_id) : (PLANS[r.plan]?.priceUsdMonthly ?? 0));
  }
  mrr = Math.round(mrr * 100) / 100;
  const u = users.rows[0];
  const act = active.rows[0];
  const a = ai.rows[0];

  return {
    generatedAt: now.toISOString(),
    days,
    users: {
      total: u.total,
      students: u.students,
      teachers: u.teachers,
      unverified: u.unverified,
      suspended: u.suspended,
      aiBlocked: u.ai_blocked,
      newToday: u.today,
      newWeek: u.week,
      newInRange: u.in_range,
      newPrevRange: u.prev_range,
      activeDay: act.day,
      activeWeek: act.week,
      activeInRange: act.in_range,
    },
    plans: Object.fromEntries(['free', 'trial', ...PAID_PLAN_IDS].map((id) => [id, bucket[id] ?? 0])),
    // Gross, before Apple's commission, from list prices in plans.json. Admin grants are counted apart: they earn nothing.
    revenue: { billedSubscribers: billed, paying, granted, monthlyUsd: mrr, ...money },
    // Summaries of the Feedback, Announcements and Admins & security / Maintenance pages.
    feedback,
    announcements,
    system,
    ai: {
      configured: aiCfg.ready,
      model: aiCfg.model,
      provider: aiCfg.provider,
      quizToday: a.quiz_today,
      chatToday: a.chat_today,
      quizMonth: a.quiz_month,
      chatMonth: a.chat_month,
    },
    daily: daily.map((r) => ({ day: r.day, signups: r.signups, users: r.users, active: r.active, paid: r.paid, quiz: r.quiz, chat: r.chat })),
    // Kept for older admin pages and tests.
    signupsByDay: daily.map((r) => ({ day: r.day, count: r.signups })),
    aiByDay: daily.map((r) => ({ day: r.day, quiz: r.quiz, chat: r.chat })),
    content: content.rows[0],
    recentAudit: recent.rows.map((r) => ({
      id: r.id,
      admin: r.admin_email,
      action: r.action,
      targetType: r.target_type,
      targetId: r.target_id,
      targetLabel: r.target_label,
      ok: typeof r.details?.ok === 'boolean' ? r.details.ok : null,
      at: r.created_at.toISOString(),
    })),
  };
}
