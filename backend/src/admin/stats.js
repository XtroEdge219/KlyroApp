import { Router } from 'express';
import { query } from '../db.js';
import { monthlyUsdForProduct, PLANS } from '../plans.js';
import { getAiConfig } from '../settings.js';
import { monthStartUtc, planBucketSql, utcDay } from './common.js';

export const statsRouter = Router();

const DAYS = 30;

/** One row per UTC day for the last [DAYS] days, zero-filled. */
async function perDay(selectSql, from) {
  const { rows } = await query(
    `SELECT to_char(d AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS day, ${selectSql}
       FROM generate_series($1::timestamptz, $1::timestamptz + interval '${DAYS - 1} days', interval '1 day') d
      GROUP BY d ORDER BY d`,
    [from],
  );
  return rows;
}

// GET /api/admin/stats — everything the dashboard shows, in one round trip.
statsRouter.get('/stats', async (_req, res) => {
  const now = new Date();
  const today = utcDay(0, now);
  const from = utcDay(DAYS - 1, now);
  const month = monthStartUtc(now);

  const [users, active, plans, paid, ai, signups, aiDays, content, recent, aiCfg] = await Promise.all([
    query(
      `SELECT count(*)::int AS total,
              count(*) FILTER (WHERE role = 'student')::int AS students,
              count(*) FILTER (WHERE role = 'teacher')::int AS teachers,
              count(*) FILTER (WHERE NOT email_verified)::int AS unverified,
              count(*) FILTER (WHERE suspended_at IS NOT NULL)::int AS suspended,
              count(*) FILTER (WHERE ai_blocked)::int AS ai_blocked,
              count(*) FILTER (WHERE created_at >= $1)::int AS today,
              count(*) FILTER (WHERE created_at >= now() - interval '7 days')::int AS week,
              count(*) FILTER (WHERE created_at >= now() - interval '30 days')::int AS month
         FROM users`,
      [today],
    ),
    query(
      `SELECT count(DISTINCT user_id) FILTER (WHERE last_used_at > now() - interval '24 hours')::int AS day,
              count(DISTINCT user_id) FILTER (WHERE last_used_at > now() - interval '7 days')::int AS week
         FROM refresh_tokens`,
    ),
    query(
      `SELECT ${planBucketSql()} AS bucket, count(*)::int AS n
         FROM users u LEFT JOIN subscriptions s ON s.user_id = u.id GROUP BY 1`,
    ),
    // Apple-billed subscribers only: admin grants are free, so they earn nothing.
    query(
      `SELECT plan, product_id, count(*)::int AS n FROM subscriptions
        WHERE plan IS NOT NULL AND status IN ('active','grace') AND access_until > now()
          AND COALESCE(environment, '') <> 'admin'
        GROUP BY plan, product_id`,
    ),
    query(
      `SELECT count(*) FILTER (WHERE kind = 'quiz' AND NOT released AND created_at >= $1)::int AS quiz_today,
              count(*) FILTER (WHERE kind = 'chat' AND created_at >= $1)::int AS chat_today,
              count(*) FILTER (WHERE kind = 'quiz' AND NOT released AND created_at >= $2)::int AS quiz_month,
              count(*) FILTER (WHERE kind = 'chat' AND created_at >= $2)::int AS chat_month
         FROM ai_usage_events WHERE created_at >= $2`,
      [today, month],
    ),
    perDay(
      `(SELECT count(*)::int FROM users u WHERE u.created_at >= d AND u.created_at < d + interval '24 hours') AS count`,
      from,
    ),
    perDay(
      `(SELECT count(*)::int FROM ai_usage_events e
         WHERE e.kind = 'quiz' AND NOT e.released AND e.created_at >= d AND e.created_at < d + interval '24 hours') AS quiz,
       (SELECT count(*)::int FROM ai_usage_events e
         WHERE e.kind = 'chat' AND e.created_at >= d AND e.created_at < d + interval '24 hours') AS chat`,
      from,
    ),
    query(
      `SELECT (SELECT count(*)::int FROM library_docs) AS docs,
              (SELECT count(*)::int FROM saved_quizzes) AS quizzes,
              (SELECT count(*)::int FROM quiz_attempts) AS attempts,
              (SELECT count(*)::int FROM flashcards) AS flashcards,
              (SELECT count(*)::int FROM classes) AS classes`,
    ),
    query(
      `SELECT id, admin_email, action, target_type, target_id, target_label, created_at
         FROM admin_audit_log ORDER BY created_at DESC, id DESC LIMIT 6`,
    ),
    getAiConfig(),
  ]);

  const bucket = Object.fromEntries(plans.rows.map((r) => [r.bucket, r.n]));
  const billed = {};
  let mrr = 0;
  for (const r of paid.rows) {
    billed[r.plan] = (billed[r.plan] ?? 0) + r.n;
    // Yearly products count as a twelfth of their price each month; no product id means the monthly list price.
    mrr += r.n * (r.product_id ? monthlyUsdForProduct(r.product_id) : (PLANS[r.plan]?.priceUsdMonthly ?? 0));
  }
  mrr = Math.round(mrr * 100) / 100;
  const u = users.rows[0];
  const a = ai.rows[0];

  res.json({
    generatedAt: now.toISOString(),
    users: {
      total: u.total,
      students: u.students,
      teachers: u.teachers,
      unverified: u.unverified,
      suspended: u.suspended,
      aiBlocked: u.ai_blocked,
      newToday: u.today,
      newWeek: u.week,
      newMonth: u.month,
      activeDay: active.rows[0].day,
      activeWeek: active.rows[0].week,
    },
    plans: {
      free: bucket.free ?? 0,
      trial: bucket.trial ?? 0,
      pro: bucket.pro ?? 0,
      max: bucket.max ?? 0,
    },
    // Gross, before Apple's commission, from list prices in plans.json.
    revenue: { billedSubscribers: billed, monthlyUsd: mrr },
    ai: {
      configured: aiCfg.ready,
      model: aiCfg.model,
      provider: aiCfg.provider,
      quizToday: a.quiz_today,
      chatToday: a.chat_today,
      quizMonth: a.quiz_month,
      chatMonth: a.chat_month,
    },
    signupsByDay: signups.map((r) => ({ day: r.day, count: r.count })),
    aiByDay: aiDays.map((r) => ({ day: r.day, quiz: r.quiz, chat: r.chat })),
    content: content.rows[0],
    recentAudit: recent.rows.map((r) => ({
      id: r.id,
      admin: r.admin_email,
      action: r.action,
      targetType: r.target_type,
      targetId: r.target_id,
      targetLabel: r.target_label,
      at: r.created_at.toISOString(),
    })),
  });
});
