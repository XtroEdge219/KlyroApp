import { randomUUID } from 'node:crypto';
import { Router } from 'express';
import { query, tx } from '../db.js';
import { HttpError, notFound } from '../http.js';
import { PAID_PLAN_IDS, assignablePlanIds, planNames } from '../plans.js';
import {
  getView,
  hasPaidAccess,
  hasTrialAccess,
  lockRow,
  recordEvent,
  resolveEntitlement,
  trialKey,
} from '../subscriptions.js';
import { DAY_MS, containsPattern, csvCell, intField, optionalText, pageOf, pageParams, sendCsv, uuidParam } from './common.js';
import { audit } from './auth.js';

export const subscriptionsRouter = Router();

const PAID_SQL = `s.plan IS NOT NULL AND s.status IN ('active','grace') AND s.access_until > now()`;
const STATES = {
  // paid, or still inside a trial
  current: `(${PAID_SQL}) OR s.trial_ends_at > now()`,
  paid: PAID_SQL,
  trial: `s.trial_ends_at > now() AND NOT (${PAID_SQL})`,
  // had a paid plan once, no longer has access
  lapsed: `s.plan IS NOT NULL AND NOT (${PAID_SQL})`,
  all: 'true',
};

// Where a plan came from: Apple, an admin grant (environment 'admin'), or the free trial.
const SOURCES = {
  apple: `${PAID_SQL} AND s.environment IS DISTINCT FROM 'admin'`,
  admin: `${PAID_SQL} AND s.environment = 'admin'`,
  trial: STATES.trial,
};
const RENEWAL = { renews: `${PAID_SQL} AND s.auto_renew`, ends: `${PAID_SQL} AND NOT s.auto_renew` };
const ENDS_WITHIN_DAYS = { '7d': 7, '30d': 30 };

// WHERE + params for the list, the export and nothing else: ?state=&plan=&source=&renewal=&ends=&q=
function subscriptionFilter(q) {
  const where = [STATES[q.state] ?? STATES.current];
  const params = [];
  const { source, renewal, ends } = q;
  if (Object.hasOwn(SOURCES, source)) where.push(SOURCES[source]);
  if (Object.hasOwn(RENEWAL, renewal)) where.push(RENEWAL[renewal]);
  if (Object.hasOwn(ENDS_WITHIN_DAYS, ends)) {
    params.push(ENDS_WITHIN_DAYS[ends]);
    const end = `COALESCE(s.access_until, s.trial_ends_at)`;
    where.push(`${end} > now() AND ${end} <= now() + make_interval(days => $${params.length}::int)`);
  }
  if (PAID_PLAN_IDS.includes(q.plan)) {
    params.push(q.plan);
    where.push(`s.plan = $${params.length}`);
  }
  if (typeof q.q === 'string' && q.q.trim()) {
    params.push(containsPattern(q.q));
    where.push(`(u.email ILIKE $${params.length} OR u.name ILIKE $${params.length})`);
  }
  return { where: where.map((w) => `(${w})`).join(' AND '), params };
}

const ORDER = 'COALESCE(s.access_until, s.trial_ends_at) DESC NULLS LAST, u.email';

function toItem(r) {
  const ent = resolveEntitlement(r);
  return {
    userId: r.user_id,
    email: r.email,
    name: r.name,
    plan: ent.plan,
    status: ent.status,
    source: r.environment === 'admin' && ent.source === 'apple' ? 'admin' : ent.source,
    expiresAt: (ent.source === 'trial' ? r.trial_ends_at : r.access_until)?.toISOString() ?? null,
    autoRenew: ent.source !== 'trial' && r.auto_renew,
    environment: r.environment,
    productId: r.product_id,
    trialEndsAt: r.trial_ends_at?.toISOString() ?? null,
    updatedAt: r.updated_at.toISOString(),
  };
}

// GET /api/admin/subscriptions?state=current|paid|trial|lapsed|all&plan=&source=&renewal=&ends=&q=&page=
subscriptionsRouter.get('/subscriptions', async (req, res) => {
  const { where, params } = subscriptionFilter(req.query);
  const paging = pageParams(req.query);
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT u.email, u.name, s.*, count(*) OVER ()::int AS total
       FROM subscriptions s JOIN users u ON u.id = s.user_id
      WHERE ${where}
      ORDER BY ${ORDER}
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  res.json(pageOf(rows.map(toItem), rows[0]?.total ?? 0, paging));
});

// GET /api/admin/subscriptions/summary — the four numbers above the list.
subscriptionsRouter.get('/subscriptions/summary', async (_req, res) => {
  const { rows } = await query(
    `SELECT count(*) FILTER (WHERE ${STATES.current})::int AS current,
            count(*) FILTER (WHERE ${STATES.paid})::int AS paid,
            count(*) FILTER (WHERE ${STATES.trial})::int AS trials,
            count(*) FILTER (WHERE (${STATES.trial}) AND s.trial_ends_at <= now() + interval '7 days')::int AS trials_ending,
            count(*) FILTER (WHERE ${SOURCES.admin})::int AS admin_grants,
            count(*) FILTER (WHERE (${SOURCES.admin}) AND s.access_until >= $1)::int AS admin_forever,
            count(*) FILTER (WHERE (${STATES.current}) AND GREATEST(s.period_started_at, s.trial_started_at) >= now() - interval '7 days')::int AS new_week
       FROM subscriptions s`,
    [new Date('2099-01-01T00:00:00Z')],
  );
  const r = rows[0];
  const perPlan = await query(`SELECT s.plan, count(*)::int AS n FROM subscriptions s WHERE ${STATES.paid} GROUP BY 1`);
  const byPlan = Object.fromEntries(PAID_PLAN_IDS.map((id) => [id, perPlan.rows.find((x) => x.plan === id)?.n ?? 0]));
  res.json({
    current: r.current,
    newThisWeek: r.new_week,
    paid: r.paid,
    byPlan,
    pro: byPlan.pro ?? 0,
    max: byPlan.max ?? 0,
    trials: r.trials,
    trialsEnding: r.trials_ending,
    adminGrants: r.admin_grants,
    adminForever: r.admin_forever,
  });
});

const EXPORT_LIMIT = 5000;
const SOURCE_LABEL = { apple: 'App Store', trial: 'Free trial', admin: 'Admin grant' };

// GET /api/admin/subscriptions/export?<same filters as the list> — CSV download, audited.
subscriptionsRouter.get('/subscriptions/export', async (req, res) => {
  const { where, params } = subscriptionFilter(req.query);
  const { rows } = await query(
    `SELECT u.email, u.name, s.* FROM subscriptions s JOIN users u ON u.id = s.user_id
      WHERE ${where} ORDER BY ${ORDER} LIMIT ${EXPORT_LIMIT}`,
    params,
  );
  const lines = [['user_id', 'name', 'email', 'plan', 'status', 'source', 'renews', 'ends', 'no_end_date', 'updated'].join(',')];
  for (const r of rows) {
    const i = toItem(r);
    lines.push(
      [
        i.userId, i.name, i.email, i.plan, i.status, SOURCE_LABEL[i.source] ?? '', i.autoRenew ? 'yes' : 'no',
        i.expiresAt && !isForeverDate(i.expiresAt) ? i.expiresAt : '', i.expiresAt && isForeverDate(i.expiresAt) ? 'yes' : '', i.updatedAt,
      ]
        .map(csvCell)
        .join(','),
    );
  }
  await audit(req, 'subscriptions.export', { type: 'subscriptions', label: `${rows.length} subscriptions`, details: { count: rows.length, state: req.query.state ?? 'current' } });
  sendCsv(res, 'studybuddy-subscriptions', lines);
});

const isForeverDate = (iso) => new Date(iso).getUTCFullYear() >= 2099;

// GET /api/admin/subscription-events?type=&userId=&page= — App Store notifications, trials, grants.
subscriptionsRouter.get('/subscription-events', async (req, res) => {
  const where = [];
  const params = [];
  if (typeof req.query.type === 'string' && req.query.type) {
    params.push(req.query.type);
    where.push(`e.type = $${params.length}`);
  }
  if (typeof req.query.userId === 'string' && req.query.userId) {
    params.push(uuidParam(req.query.userId));
    where.push(`e.user_id = $${params.length}`);
  }
  const paging = pageParams(req.query);
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT e.id, e.user_id, e.source, e.type, e.subtype, e.created_at, u.email, u.name, count(*) OVER ()::int AS total
       FROM subscription_events e LEFT JOIN users u ON u.id = e.user_id
      ${where.length ? `WHERE ${where.join(' AND ')}` : ''}
      ORDER BY e.created_at DESC, e.id DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  res.json(
    pageOf(
      rows.map((r) => ({
        id: r.id,
        userId: r.user_id,
        email: r.email,
        name: r.name,
        source: r.source,
        type: r.type,
        subtype: r.subtype,
        at: r.created_at.toISOString(),
      })),
      rows[0]?.total ?? 0,
      paging,
    ),
  );
});

async function loadUser(db, id) {
  const { rows } = await db.query('SELECT id, email FROM users WHERE id = $1', [id]);
  if (!rows[0]) throw notFound('No such user.');
  return rows[0];
}

// Ends an admin-granted plan right now. A row that once held a real App Store chain is kept
// (expired) so its history stays consistent; a pure grant goes back to a blank row.
async function endAdminGrant(db, id, row) {
  if (row.original_transaction_id) {
    await db.query(
      `UPDATE subscriptions SET status = 'expired', access_until = now(), auto_renew = false, updated_at = now()
        WHERE user_id = $1`,
      [id],
    );
  } else {
    await db.query(
      `UPDATE subscriptions SET plan = NULL, status = 'none', product_id = NULL, environment = NULL,
              period_started_at = NULL, access_until = NULL, auto_renew = true, updated_at = now()
        WHERE user_id = $1`,
      [id],
    );
  }
}

// "No end date" is stored as a far-future date so every expiry check keeps working unchanged.
export const FOREVER = new Date('2100-01-01T00:00:00Z');

const MAX_YEARS_AHEAD = 10;

// 'YYYY-MM-DD' (the last day of access, UTC) or a full ISO time. Null when not given.
function parseUntil(value) {
  if (value === undefined || value === null || value === '') return null;
  const text = String(value);
  const date = /^\d{4}-\d{2}-\d{2}$/.test(text) ? new Date(`${text}T23:59:59Z`) : new Date(text);
  const limit = new Date();
  limit.setUTCFullYear(limit.getUTCFullYear() + MAX_YEARS_AHEAD);
  if (Number.isNaN(date.getTime()) || date <= new Date() || date > limit) {
    throw new HttpError(400, `Pick an end date in the future, up to ${MAX_YEARS_AHEAD} years ahead.`, 'invalid_field');
  }
  return date;
}

const target = (u, details) => ({ type: 'user', id: u.id, label: u.email, details });

// POST /api/admin/users/:id/subscription/grant — { plan, days, note? }
// Gives a free Pro/Max period (support gesture, giveaway, refund goodwill). Granting again
// while a grant is running extends it. Never overrides a live App Store subscription.
subscriptionsRouter.post('/users/:id/subscription/grant', async (req, res) => {
  const id = uuidParam(req.params.id);
  const plan = String(req.body.plan);
  if (!assignablePlanIds().includes(plan)) throw new HttpError(400, `Choose ${planNames()}.`, 'invalid_field');
  const days = intField(req.body.days, 'Days', { min: 1, max: 365 });
  const note = optionalText(req.body.note, 'Note', 200);

  const user = await tx(async (db) => {
    const user = await loadUser(db, id);
    const row = await lockRow(db, id);
    const now = new Date();
    const paid = hasPaidAccess(row, now);
    if (paid && row.environment !== 'admin') {
      throw new HttpError(409, 'This user has an active App Store subscription.', 'has_subscription');
    }
    const base = paid ? new Date(row.access_until) : now;
    const until = new Date(base.getTime() + days * DAY_MS);
    await db.query(
      // last_signed_at = now makes older App Store notifications for a previous (lapsed)
      // chain look stale, so they cannot overwrite the grant; a real new purchase still can.
      `UPDATE subscriptions SET plan = $2, status = 'active', product_id = NULL, environment = 'admin',
              provider = 'apple', period_started_at = $3, access_until = $4, auto_renew = false, pending_plan = NULL,
              last_signed_at = GREATEST(last_signed_at, now()), updated_at = now()
        WHERE user_id = $1`,
      [id, plan, paid ? row.period_started_at : now, until],
    );
    await recordEvent(db, id, 'admin', `grant:${randomUUID()}`, 'ADMIN_GRANT', plan);
    await audit(req, 'subscription.grant', target(user, { plan, days, note, until: until.toISOString() }), db);
    return user;
  });
  res.json({ ok: true, subscription: (await getView(id, user.email)).status });
});

// POST /api/admin/users/:id/subscription/set — { plan: 'free'|'pro'|'max', until?: 'YYYY-MM-DD', days?: 1..365, forever?: true, note? }
// The one control the panel uses to put a user on a plan. Pro/Max replace the current admin
// grant (no end given while a grant is running keeps its end date; `until` is the last day of access); Free ends the grant and any
// running trial. A live App Store subscription is never touched: Apple owns that one.
subscriptionsRouter.post('/users/:id/subscription/set', async (req, res) => {
  const id = uuidParam(req.params.id);
  const plan = String(req.body.plan);
  if (plan !== 'free' && !assignablePlanIds().includes(plan)) {
    throw new HttpError(400, `Choose Free, ${planNames()}.`, 'invalid_field');
  }
  const note = optionalText(req.body.note, 'Note', 200);
  const forever = req.body.forever === true;
  const days = req.body.days === undefined || req.body.days === null || req.body.days === '' ? null : intField(req.body.days, 'Days', { min: 1, max: 365 });

  const untilDate = plan === 'free' || forever ? null : parseUntil(req.body.until);

  const user = await tx(async (db) => {
    const user = await loadUser(db, id);
    const row = await lockRow(db, id);
    const now = new Date();
    const paid = hasPaidAccess(row, now);
    if (paid && row.environment !== 'admin') {
      throw new HttpError(409, 'This user pays through the App Store. Their plan is managed in Apple’s subscriptions.', 'has_subscription');
    }
    const from = paid ? row.plan : hasTrialAccess(row, now) ? 'trial' : 'free';

    if (plan === 'free') {
      if (paid) await endAdminGrant(db, id, row);
      if (hasTrialAccess(row, now)) {
        // Trial start stays on record, so the trial is not offered again.
        await db.query('UPDATE subscriptions SET trial_ends_at = now(), updated_at = now() WHERE user_id = $1', [id]);
      }
      await recordEvent(db, id, 'admin', `set:${randomUUID()}`, 'ADMIN_SET_FREE', row.plan);
      await audit(req, 'subscription.set', target(user, { from, to: 'free', note }), db);
      return user;
    }

    let until;
    if (forever) until = FOREVER;
    else if (untilDate) until = untilDate;
    else if (days) until = new Date(now.getTime() + days * DAY_MS);
    else if (paid) until = new Date(row.access_until);
    else throw new HttpError(400, 'Pick an end date, or choose "No end date".', 'invalid_field');

    await db.query(
      `UPDATE subscriptions SET plan = $2, status = 'active', product_id = NULL, environment = 'admin',
              provider = 'apple', period_started_at = $3, access_until = $4, auto_renew = false, pending_plan = NULL,
              last_signed_at = GREATEST(last_signed_at, now()), updated_at = now()
        WHERE user_id = $1`,
      [id, plan, paid ? row.period_started_at : now, until],
    );
    await recordEvent(db, id, 'admin', `set:${randomUUID()}`, 'ADMIN_SET_PLAN', plan);
    await audit(req, 'subscription.set', target(user, { from, to: plan, forever, days: untilDate ? null : days, note, until: forever ? null : until.toISOString() }), db);
    return user;
  });
  res.json({ ok: true, subscription: (await getView(id, user.email)).status });
});

// POST /api/admin/users/:id/subscription/revoke — ends an admin grant immediately.
subscriptionsRouter.post('/users/:id/subscription/revoke', async (req, res) => {
  const id = uuidParam(req.params.id);
  await tx(async (db) => {
    const user = await loadUser(db, id);
    const row = await lockRow(db, id);
    if (!(hasPaidAccess(row) && row.environment === 'admin')) {
      throw new HttpError(409, 'There is no admin-granted plan to revoke. App Store subscriptions are managed in Apple.', 'no_grant');
    }
    await endAdminGrant(db, id, row);
    await recordEvent(db, id, 'admin', `revoke:${randomUUID()}`, 'ADMIN_REVOKE', row.plan);
    await audit(req, 'subscription.revoke', target(user, { plan: row.plan }), db);
  });
  res.json({ ok: true });
});

// POST /api/admin/users/:id/trial/extend — { days }. Starts a trial for someone who never had one.
subscriptionsRouter.post('/users/:id/trial/extend', async (req, res) => {
  const id = uuidParam(req.params.id);
  const days = intField(req.body.days, 'Days', { min: 1, max: 90 });
  await tx(async (db) => {
    const user = await loadUser(db, id);
    const row = await lockRow(db, id);
    const now = new Date();
    if (hasPaidAccess(row, now)) {
      throw new HttpError(409, 'This user already has a paid plan.', 'has_subscription');
    }
    const base = hasTrialAccess(row, now) ? new Date(row.trial_ends_at) : now;
    const ends = new Date(base.getTime() + days * DAY_MS);
    await db.query(
      `UPDATE subscriptions SET trial_started_at = COALESCE(trial_started_at, $2), trial_ends_at = $3, updated_at = now()
        WHERE user_id = $1`,
      [id, now, ends],
    );
    // Same bookkeeping as a normal trial start, so deleting + re-registering won't give another.
    await db.query('INSERT INTO trial_claims (email_hash) VALUES ($1) ON CONFLICT DO NOTHING', [trialKey(user.email)]);
    await recordEvent(db, id, 'admin', `trial-extend:${randomUUID()}`, 'ADMIN_TRIAL_EXTEND');
    await audit(req, 'trial.extend', target(user, { days, until: ends.toISOString() }), db);
  });
  res.json({ ok: true });
});

// POST /api/admin/users/:id/trial/reset — makes the free trial available to the user again.
subscriptionsRouter.post('/users/:id/trial/reset', async (req, res) => {
  const id = uuidParam(req.params.id);
  await tx(async (db) => {
    const user = await loadUser(db, id);
    const row = await lockRow(db, id);
    if (row.plan || row.original_transaction_id) {
      throw new HttpError(409, 'This user has had a paid plan, so the trial cannot be offered again.', 'not_eligible');
    }
    await db.query(
      'UPDATE subscriptions SET trial_started_at = NULL, trial_ends_at = NULL, updated_at = now() WHERE user_id = $1',
      [id],
    );
    await db.query('DELETE FROM trial_claims WHERE email_hash = $1', [trialKey(user.email)]);
    await recordEvent(db, id, 'admin', `trial-reset:${randomUUID()}`, 'ADMIN_TRIAL_RESET');
    await audit(req, 'trial.reset', target(user), db);
  });
  res.json({ ok: true });
});
