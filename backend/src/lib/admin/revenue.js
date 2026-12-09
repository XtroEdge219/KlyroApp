import { query } from '../db.js';
import { monthlyUsdForProduct, PLANS } from '../plans.js';
import { utcDay } from './common.js';

// GET /api/admin/revenue?days=30|90|365 — the Revenue page: new paying customers, cancellations, refunds,
// churn and trial → paid conversion, from subscription_events (the store/Stripe audit trail) and subscriptions.
// Admin grants never count: nobody paid for them.

const RANGES = [30, 90, 365];
const rangeOf = (q) => (RANGES.includes(Number(q)) ? Number(q) : 30);

// SQL predicates over subscription_events `e`.
// A payment of any kind (purchase, renewal, client-reported transaction): a user's FIRST one makes them a new customer.
const PAID = `(e.source = 'client'
  OR (e.source = 'apple_notification' AND e.type IN ('SUBSCRIBED','DID_RENEW','OFFER_REDEEMED'))
  OR (e.source IN ('stripe','stripe_event') AND e.type IN ('CHECKOUT_CONFIRMED','customer.subscription.created','invoice.paid','invoice.payment_succeeded')))`;
// Renewal switched off: access continues to the end of the period, then ends.
const CANCELLED = `((e.source = 'apple_notification' AND e.type = 'DID_CHANGE_RENEWAL_STATUS' AND e.subtype = 'AUTO_RENEW_DISABLED')
  OR (e.source IN ('stripe','stripe_event') AND e.type = 'SUBSCRIPTION_CANCEL_SCHEDULED'))`;
// Access actually ended (after a cancellation, failed billing, or a refund).
const ENDED = `((e.source = 'apple_notification' AND e.type IN ('EXPIRED','GRACE_PERIOD_EXPIRED'))
  OR (e.source IN ('stripe','stripe_event') AND e.type = 'customer.subscription.deleted'))`;
const REFUND = `((e.source = 'apple_notification' AND e.type = 'REFUND')
  OR (e.source = 'stripe_event' AND e.type = 'charge.refunded'))`;
const RESUMED = `((e.source = 'apple_notification' AND e.type = 'DID_CHANGE_RENEWAL_STATUS' AND e.subtype = 'AUTO_RENEW_ENABLED')
  OR (e.source IN ('stripe','stripe_event') AND e.type = 'SUBSCRIPTION_RESUMED'))`;

const KIND = `CASE WHEN ${REFUND} THEN 'refund' WHEN ${CANCELLED} THEN 'cancelled' WHEN ${ENDED} THEN 'ended'
  WHEN ${RESUMED} THEN 'resumed' WHEN ${PAID} THEN 'payment' END`;

/** The Overview's Revenue card: what happened since [from], plus who is set to stop renewing. Same rules as the report. */
export async function revenueSnapshot(from) {
  const [first, totals, trials, cancelling] = await Promise.all([
    query(
      `SELECT count(*)::int AS n FROM (
         SELECT min(e.created_at) AS first FROM subscription_events e
          WHERE e.user_id IS NOT NULL AND ${PAID} GROUP BY e.user_id) f
        WHERE f.first >= $1`,
      [from],
    ),
    query(
      `SELECT count(DISTINCT e.user_id) FILTER (WHERE ${CANCELLED})::int AS cancelled,
              count(DISTINCT e.user_id) FILTER (WHERE ${ENDED})::int AS ended,
              count(*) FILTER (WHERE ${REFUND})::int AS refunds
         FROM subscription_events e WHERE e.created_at >= $1`,
      [from],
    ),
    query(
      `SELECT count(*) FILTER (WHERE s.trial_ends_at > now())::int AS running,
              count(*) FILTER (WHERE s.trial_started_at >= $1 AND s.trial_ends_at <= now())::int AS finished,
              count(*) FILTER (WHERE s.trial_started_at >= $1 AND s.trial_ends_at <= now() AND EXISTS (
                SELECT 1 FROM subscription_events e WHERE e.user_id = s.user_id AND ${PAID}
                   AND e.created_at >= s.trial_started_at))::int AS converted
         FROM subscriptions s WHERE s.trial_started_at IS NOT NULL`,
      [from],
    ),
    query(
      `SELECT count(*)::int AS n FROM subscriptions
        WHERE plan IS NOT NULL AND status IN ('active','grace') AND access_until > now()
          AND COALESCE(environment, '') <> 'admin' AND NOT COALESCE(auto_renew, false)`,
    ),
  ]);
  const t = totals.rows[0];
  const tr = trials.rows[0];
  return {
    newPaid: first.rows[0].n,
    cancelled: t.cancelled,
    ended: t.ended,
    refunds: t.refunds,
    cancelling: cancelling.rows[0].n,
    trialsRunning: tr.running,
    trialsFinished: tr.finished,
    trialsConverted: tr.converted,
    conversionRate: tr.finished ? Math.round((tr.converted / tr.finished) * 1000) / 10 : null,
  };
}

export async function revenueReport(req) {
  const days = rangeOf(req.query?.days);
  const from = utcDay(days - 1);

  const [first, daily, totals, refunds, current, trials, recent] = await Promise.all([
    // New paying customers: people whose first-ever payment falls in the range.
    query(
      `SELECT count(*)::int AS n FROM (
         SELECT e.user_id, min(e.created_at) AS first FROM subscription_events e
          WHERE e.user_id IS NOT NULL AND ${PAID} GROUP BY e.user_id) f
        WHERE f.first >= $1`,
      [from],
    ),
    query(
      `WITH days AS (SELECT d::date AS day FROM generate_series($1::date, (now() AT TIME ZONE 'UTC')::date, interval '1 day') d),
            firsts AS (SELECT (min(e.created_at) AT TIME ZONE 'UTC')::date AS day FROM subscription_events e
                        WHERE e.user_id IS NOT NULL AND ${PAID} GROUP BY e.user_id),
            ev AS (SELECT (e.created_at AT TIME ZONE 'UTC')::date AS day, ${KIND} AS kind, e.user_id
                     FROM subscription_events e WHERE e.created_at >= $1)
       SELECT to_char(days.day, 'YYYY-MM-DD') AS day,
              (SELECT count(*) FROM firsts WHERE firsts.day = days.day)::int AS new,
              (SELECT count(DISTINCT user_id) FROM ev WHERE ev.day = days.day AND kind = 'cancelled')::int AS cancelled,
              (SELECT count(DISTINCT user_id) FROM ev WHERE ev.day = days.day AND kind = 'ended')::int AS ended,
              (SELECT count(*) FROM ev WHERE ev.day = days.day AND kind = 'refund')::int AS refunds
         FROM days ORDER BY days.day`,
      [from],
    ),
    query(
      `SELECT count(DISTINCT e.user_id) FILTER (WHERE ${CANCELLED})::int AS cancelled,
              count(DISTINCT e.user_id) FILTER (WHERE ${ENDED})::int AS ended,
              count(DISTINCT e.user_id) FILTER (WHERE ${RESUMED})::int AS resumed,
              count(*) FILTER (WHERE ${REFUND})::int AS refunds
         FROM subscription_events e WHERE e.created_at >= $1`,
      [from],
    ),
    // Card refunds carry an amount; App Store refunds don't (Apple doesn't send one).
    query(
      `SELECT upper(COALESCE(currency, '')) AS currency, sum(amount_cents)::bigint AS cents, count(*)::int AS n
         FROM subscription_events e WHERE e.created_at >= $1 AND ${REFUND} AND amount_cents IS NOT NULL
        GROUP BY 1 ORDER BY 2 DESC`,
      [from],
    ),
    query(
      `SELECT plan, product_id, auto_renew, provider, count(*)::int AS n FROM subscriptions
        WHERE plan IS NOT NULL AND status IN ('active','grace') AND access_until > now()
          AND COALESCE(environment, '') <> 'admin'
        GROUP BY plan, product_id, auto_renew, provider`,
    ),
    // Trials that started in the range and have finished: how many paid at any point after the trial began.
    query(
      `SELECT count(*)::int AS started,
              count(*) FILTER (WHERE s.trial_ends_at <= now())::int AS finished,
              count(*) FILTER (WHERE s.trial_ends_at <= now() AND EXISTS (
                SELECT 1 FROM subscription_events e WHERE e.user_id = s.user_id AND ${PAID}
                   AND e.created_at >= s.trial_started_at))::int AS converted,
              count(*) FILTER (WHERE s.trial_ends_at > now())::int AS running
         FROM subscriptions s WHERE s.trial_started_at >= $1`,
      [from],
    ),
    query(
      `SELECT e.id, e.source, e.type, e.subtype, e.amount_cents, e.currency, e.created_at, ${KIND} AS kind,
              u.id AS user_id, u.email, u.name
         FROM subscription_events e LEFT JOIN users u ON u.id = e.user_id
        WHERE e.created_at >= $1 AND (${REFUND} OR ${CANCELLED} OR ${ENDED} OR ${RESUMED})
        ORDER BY e.created_at DESC, e.id DESC LIMIT 25`,
      [from],
    ),
  ]);

  let paying = 0;
  let mrr = 0;
  let renewing = 0;
  const byPlan = {};
  for (const r of current.rows) {
    paying += r.n;
    if (r.auto_renew) renewing += r.n;
    mrr += r.n * (r.product_id ? monthlyUsdForProduct(r.product_id) : (PLANS[r.plan]?.priceUsdMonthly ?? 0));
    byPlan[r.plan] = (byPlan[r.plan] ?? 0) + r.n;
  }
  const t = totals.rows[0];
  const newPaid = first.rows[0].n;
  // Paying at the start of the range ≈ paying now − new + ended. An estimate: subscription_events is the only history.
  const atStart = Math.max(0, paying - newPaid + t.ended);
  const tr = trials.rows[0];

  return {
    days,
    from: from.toISOString(),
    now: {
      paying,
      renewing,
      cancelling: paying - renewing,
      monthlyUsd: Math.round(mrr * 100) / 100,
      byPlan: Object.entries(byPlan).map(([plan, n]) => ({ plan, label: PLANS[plan]?.name ?? plan, n })),
    },
    period: {
      newPaid,
      cancelled: t.cancelled,
      resumed: t.resumed,
      ended: t.ended,
      refunds: t.refunds,
      refundAmounts: refunds.rows.map((r) => ({ currency: r.currency || 'USD', cents: Number(r.cents), count: r.n })),
      payingAtStart: atStart,
      churnRate: atStart ? Math.round((t.ended / atStart) * 1000) / 10 : null,
    },
    trials: {
      started: tr.started,
      finished: tr.finished,
      running: tr.running,
      converted: tr.converted,
      conversionRate: tr.finished ? Math.round((tr.converted / tr.finished) * 1000) / 10 : null,
    },
    daily: daily.rows,
    recent: recent.rows.map((r) => ({
      id: String(r.id),
      kind: r.kind,
      source: r.source.startsWith('stripe') ? 'card' : r.source === 'apple_notification' ? 'apple' : r.source,
      type: r.type,
      subtype: r.subtype,
      amountCents: r.amount_cents,
      currency: r.currency ? r.currency.toUpperCase() : null,
      at: r.created_at.toISOString(),
      user: r.user_id ? { id: r.user_id, email: r.email, name: r.name } : null,
    })),
  };
}
