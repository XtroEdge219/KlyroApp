import { query } from '../db.js';
import { HttpError, notFound } from '../http.js';
import { limitsFor, TRIAL_PLAN } from '../plans.js';
import { getAiConfig } from '../settings.js';
import { containsPattern, monthStartUtc, optionalText, pageOf, pageParams, planBucketSql, utcDay, uuidParam } from './common.js';
import { audit } from './auth.js';


const DAYS = 30;
const quizLimit = (bucket) => limitsFor(bucket === 'trial' ? TRIAL_PLAN : bucket).aiQuizzesPerMonth;

// GET /api/admin/ai/overview
export async function aiOverview(req) {
  const now = new Date();
  const today = utcDay(0, now);
  const month = monthStartUtc(now);
  const from = utcDay(DAYS - 1, now);

  const [totals, byDay, top, blocked, health, byModel] = await Promise.all([
    query(
      `SELECT count(*) FILTER (WHERE kind IN ('quiz','set') AND NOT released AND created_at >= $1)::int AS quiz_today,
              count(*) FILTER (WHERE kind = 'chat' AND created_at >= $1)::int AS chat_today,
              count(*) FILTER (WHERE kind IN ('quiz','set') AND NOT released)::int AS quiz_month,
              count(*) FILTER (WHERE kind = 'chat')::int AS chat_month,
              count(*) FILTER (WHERE kind = 'set' AND NOT released)::int AS sets_month,
              count(*) FILTER (WHERE kind IN ('quiz','set') AND released)::int AS quiz_released,
              count(DISTINCT user_id)::int AS users_month
         FROM ai_usage_events WHERE created_at >= $2`,
      [today, month],
    ),
    query(
      `SELECT to_char(d AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS day,
              (SELECT count(*)::int FROM ai_usage_events e
                WHERE e.kind IN ('quiz','set') AND NOT e.released AND e.created_at >= d AND e.created_at < d + interval '24 hours') AS quiz,
              (SELECT count(*)::int FROM ai_usage_events e
                WHERE e.kind = 'chat' AND e.created_at >= d AND e.created_at < d + interval '24 hours') AS chat
         FROM generate_series($1::timestamptz, $1::timestamptz + interval '${DAYS - 1} days', interval '1 day') d
        ORDER BY d`,
      [from],
    ),
    query(
      `SELECT u.id, u.email, u.name, u.ai_blocked, ${planBucketSql()} AS plan, m.quiz, m.chat
         FROM (SELECT user_id,
                      count(*) FILTER (WHERE kind IN ('quiz','set') AND NOT released)::int AS quiz,
                      count(*) FILTER (WHERE kind = 'chat')::int AS chat
                 FROM ai_usage_events WHERE created_at >= $1 GROUP BY user_id) m
         JOIN users u ON u.id = m.user_id LEFT JOIN subscriptions s ON s.user_id = u.id
        WHERE m.quiz + m.chat > 0
        ORDER BY m.quiz + m.chat DESC, u.email
        LIMIT 8`,
      [month],
    ),
    query('SELECT count(*)::int AS n FROM users WHERE ai_blocked'),
    query(
      `SELECT count(*) FILTER (WHERE kind = 'chat_error')::int AS errors,
              COALESCE(sum(COALESCE(prompt_tokens, 0)), 0)::bigint AS prompt_tokens,
              COALESCE(sum(COALESCE(completion_tokens, 0)), 0)::bigint AS completion_tokens,
              COALESCE(round(avg(latency_ms) FILTER (WHERE kind = 'chat')), 0)::int AS avg_latency_ms,
              max(created_at) FILTER (WHERE kind = 'chat') AS last_ok_at,
              max(created_at) FILTER (WHERE kind = 'chat_error') AS last_error_at
         FROM ai_usage_events WHERE created_at >= $1`,
      [month],
    ),
    query(
      `SELECT COALESCE(model, 'unknown') AS model, COALESCE(provider, '') AS provider,
              count(*) FILTER (WHERE kind = 'chat')::int AS calls,
              count(*) FILTER (WHERE kind = 'chat_error')::int AS errors,
              COALESCE(sum(COALESCE(prompt_tokens, 0) + COALESCE(completion_tokens, 0)), 0)::bigint AS tokens
         FROM ai_usage_events WHERE created_at >= $1 AND kind IN ('chat','chat_error')
        GROUP BY 1, 2 ORDER BY calls DESC, model LIMIT 8`,
      [month],
    ),
  ]);

  const t = totals.rows[0];
  const cfg = await getAiConfig();
  return {
    configured: cfg.ready,
    enabled: cfg.enabled,
    model: cfg.model,
    provider: cfg.provider,
    perMinute: cfg.perMinute,
    today: { quiz: t.quiz_today, chat: t.chat_today },
    // quiz = every generation that uses the monthly quota (quizzes and question sets); sets = the question-set share of it.
    month: { quiz: t.quiz_month, sets: t.sets_month, chat: t.chat_month, released: t.quiz_released, users: t.users_month },
    byDay: byDay.rows,
    topUsers: top.rows.map((r) => ({
      id: r.id,
      email: r.email,
      name: r.name,
      plan: r.plan,
      aiBlocked: r.ai_blocked,
      quiz: r.quiz,
      quizLimit: quizLimit(r.plan),
      chat: r.chat,
    })),
    blockedUsers: blocked.rows[0].n,
    health: {
      errorsMonth: health.rows[0].errors,
      promptTokens: Number(health.rows[0].prompt_tokens),
      completionTokens: Number(health.rows[0].completion_tokens),
      avgLatencyMs: health.rows[0].avg_latency_ms,
      lastOkAt: health.rows[0].last_ok_at?.toISOString() ?? null,
      lastErrorAt: health.rows[0].last_error_at?.toISOString() ?? null,
    },
    byModel: byModel.rows.map((r) => ({ model: r.model, provider: r.provider, calls: r.calls, errors: r.errors, tokens: Number(r.tokens) })),
  };
}

// GET /api/admin/ai/users?filter=used|blocked|all&q=&page=
export async function aiUsers(req) {
  const params = [monthStartUtc()];
  const where = [];
  const filter = req.query.filter;
  if (filter === 'blocked') where.push('u.ai_blocked');
  else if (filter !== 'all') where.push('(u.ai_blocked OR COALESCE(m.quiz, 0) + COALESCE(m.chat, 0) > 0)');
  if (typeof req.query.q === 'string' && req.query.q.trim()) {
    params.push(containsPattern(req.query.q));
    where.push(`(u.email ILIKE $${params.length} OR u.name ILIKE $${params.length})`);
  }
  const paging = pageParams(req.query);
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT u.id, u.email, u.name, u.ai_blocked, ${planBucketSql()} AS plan,
            COALESCE(m.quiz, 0)::int AS quiz, COALESCE(m.chat, 0)::int AS chat, COALESCE(m.tokens, 0)::bigint AS tokens, count(*) OVER ()::int AS total
       FROM users u
       LEFT JOIN subscriptions s ON s.user_id = u.id
       LEFT JOIN (SELECT user_id,
                         count(*) FILTER (WHERE kind IN ('quiz','set') AND NOT released) AS quiz,
                         count(*) FILTER (WHERE kind = 'chat') AS chat,
                         sum(COALESCE(prompt_tokens, 0) + COALESCE(completion_tokens, 0)) AS tokens
                    FROM ai_usage_events WHERE created_at >= $1 GROUP BY user_id) m ON m.user_id = u.id
      ${where.length ? `WHERE ${where.join(' AND ')}` : ''}
      ORDER BY COALESCE(m.quiz, 0) + COALESCE(m.chat, 0) DESC, u.email
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return pageOf(
    rows.map((r) => ({
      id: r.id,
      email: r.email,
      name: r.name,
      plan: r.plan,
      aiBlocked: r.ai_blocked,
      quiz: r.quiz,
      quizLimit: quizLimit(r.plan),
      chat: r.chat,
      tokens: Number(r.tokens),
    })),
    rows[0]?.total ?? 0,
    paging,
  );
}

// GET /api/admin/ai/calls?filter=all|errors&q=&page= — the latest AI calls: who, which model, how big, how fast.
export async function aiCalls(req) {
  const params = [];
  const where = ["e.kind IN ('chat','chat_error')"];
  if (req.query.filter === 'errors') where.push("e.kind = 'chat_error'");
  if (typeof req.query.q === 'string' && req.query.q.trim()) {
    params.push(containsPattern(req.query.q));
    where.push(`(u.email ILIKE $${params.length} OR u.name ILIKE $${params.length} OR e.model ILIKE $${params.length})`);
  }
  const paging = pageParams(req.query);
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT e.id, e.kind, e.model, e.provider, e.prompt_tokens, e.completion_tokens, e.latency_ms, e.error_code,
            e.created_at, u.id AS user_id, u.email, u.name, count(*) OVER ()::int AS total
       FROM ai_usage_events e JOIN users u ON u.id = e.user_id
      WHERE ${where.join(' AND ')}
      ORDER BY e.created_at DESC, e.id DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return pageOf(
    rows.map((r) => ({
      id: r.id,
      ok: r.kind === 'chat',
      model: r.model,
      provider: r.provider,
      promptTokens: r.prompt_tokens,
      completionTokens: r.completion_tokens,
      latencyMs: r.latency_ms,
      errorCode: r.error_code,
      at: r.created_at.toISOString(),
      user: { id: r.user_id, email: r.email, name: r.name },
    })),
    rows[0]?.total ?? 0,
    paging,
  );
}

async function loadUser(id) {
  const { rows } = await query('SELECT id, email FROM users WHERE id = $1', [id]);
  if (!rows[0]) throw notFound('No such user.');
  return rows[0];
}

const target = (u, details) => ({ type: 'user', id: u.id, label: u.email, details });

// POST /api/admin/users/:id/ai/block — { blocked: boolean, reason? }
export async function setAiBlocked(req) {
  if (typeof req.body.blocked !== 'boolean') {
    throw new HttpError(400, 'Say whether AI should be blocked or allowed.', 'invalid_field');
  }
  const user = await loadUser(uuidParam(req.params.id));
  const reason = optionalText(req.body.reason, 'Reason', 300);
  await query('UPDATE users SET ai_blocked = $2, updated_at = now() WHERE id = $1', [user.id, req.body.blocked]);
  await audit(req, req.body.blocked ? 'ai.block' : 'ai.unblock', target(user, { reason }));
  return { ok: true };
}

// POST /api/admin/users/:id/ai/reset-quota — gives back this month's quiz and question-set generations.
export async function resetAiQuota(req) {
  const user = await loadUser(uuidParam(req.params.id));
  const { rowCount } = await query(
    `UPDATE ai_usage_events SET released = true
      WHERE user_id = $1 AND kind IN ('quiz','set') AND NOT released AND created_at >= $2`,
    [user.id, monthStartUtc()],
  );
  await audit(req, 'ai.reset_quota', target(user, { released: rowCount }));
  return { ok: true, released: rowCount };
}
