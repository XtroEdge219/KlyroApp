// Card subscriptions through Stripe (web and any non-iOS app). Apple remains the only way to
// pay inside the iOS app; this module never touches those rows.
//
// Stripe is the source of truth for a Stripe subscription: every webhook and every
// "I came back from checkout" call re-reads the subscription from Stripe and stores that,
// so a late or out-of-order event can never roll the state back.
import { randomUUID } from 'node:crypto';
import { config } from './config.js';
import { query, tx } from './db.js';
import { HttpError } from './http.js';
import { billingForProduct, PLANS, planForProduct, planNames } from './plans.js';
import { getView, hasPaidAccess, lockRow, recordEvent, writeState } from './subscriptions.js';
import { stripeCall } from './stripe.js';

const DAY_S = 24 * 60 * 60;
const GRACE_DAYS = 3;
const LIVE = ['active', 'trialing', 'past_due'];
const isUuid = (v) => typeof v === 'string' && /^[0-9a-f-]{36}$/i.test(v);
const date = (seconds) => (seconds == null ? null : new Date(seconds * 1000));

// ───────── Catalogue ─────────

/** The StudyBuddy product id (also the Stripe price lookup key) for a plan + billing period. */
export function productIdFor(plan, billing) {
  const p = PLANS[plan];
  const id = billing === 'yearly' ? p?.productIdYearly : p?.productId;
  if (!id || p.active === false || !['monthly', 'yearly'].includes(billing)) {
    throw new HttpError(400, `Choose ${planNames()}, billed monthly or yearly.`, 'invalid_field');
  }
  return id;
}

/**
 * Finds the Stripe price for a product id, creating it (and its Stripe product) on first use,
 * so the plan catalogue in plans.json is all that needs configuring. A changed list price
 * gets a new price; existing subscribers keep the one they signed up at.
 */
export async function priceIdFor(stripe, productId) {
  const plan = planForProduct(productId);
  const yearly = billingForProduct(productId) === 'yearly';
  const usd = yearly ? PLANS[plan].priceUsdYearly : PLANS[plan].priceUsdMonthly;
  const cents = Math.round(usd * 100);
  const found = await stripe.prices.list({ lookup_keys: [productId], active: true, limit: 1 });
  const existing = found.data[0];
  if (existing && existing.unit_amount === cents && existing.currency === 'usd') return existing.id;
  const created = await stripe.prices.create({
    currency: 'usd',
    unit_amount: cents,
    recurring: { interval: yearly ? 'year' : 'month' },
    lookup_key: productId,
    transfer_lookup_key: true,
    product_data: { name: `StudyBuddy ${PLANS[plan].name}`, metadata: { plan } },
    metadata: { productId },
  });
  return created.id;
}

// ───────── Stripe subscription → stored state ─────────

/** Period bounds moved onto the subscription item in newer Stripe API versions. */
function periodOf(sub) {
  const item = sub.items?.data?.[0];
  return {
    start: date(sub.current_period_start ?? item?.current_period_start),
    end: date(sub.current_period_end ?? item?.current_period_end),
  };
}

const idOf = (v) => (typeof v === 'string' ? v : (v?.id ?? null));

/** Pure: the row state a Stripe subscription implies, or null when it isn't ours / isn't paid yet. */
export function deriveStripeState(sub, now = new Date()) {
  const item = sub.items?.data?.[0];
  const productId = item?.price?.lookup_key ?? sub.metadata?.productId;
  const plan = planForProduct(productId);
  if (!plan || sub.status === 'incomplete') return null;
  const { start, end } = periodOf(sub);
  if (!end) return null;

  const renewing = !sub.cancel_at_period_end && !sub.cancel_at;
  let status;
  let accessUntil = end;
  let autoRenew = renewing;
  switch (sub.status) {
    case 'active':
    case 'trialing':
      status = 'active';
      break;
    case 'past_due':
      // The card failed: keep access for a few days while Stripe retries.
      status = 'grace';
      accessUntil = end > now ? end : new Date(end.getTime() + GRACE_DAYS * DAY_S * 1000);
      break;
    case 'unpaid':
      status = 'billing_retry';
      autoRenew = false;
      break;
    default: // canceled, incomplete_expired, paused
      status = 'expired';
      autoRenew = false;
      accessUntil = date(sub.ended_at ?? sub.canceled_at) ?? end;
  }
  return {
    plan,
    status,
    product_id: productId,
    original_transaction_id: sub.id,
    latest_transaction_id: idOf(sub.latest_invoice),
    environment: sub.livemode ? 'Production' : 'Sandbox',
    period_started_at: start,
    access_until: accessUntil,
    auto_renew: autoRenew,
    pending_plan: null,
    provider: 'stripe',
  };
}

async function ownerOf(db, sub) {
  const hint = sub.metadata?.userId;
  if (isUuid(hint)) {
    const { rowCount } = await db.query('SELECT 1 FROM users WHERE id = $1', [hint]);
    if (rowCount) return hint;
  }
  const customer = idOf(sub.customer);
  if (customer) {
    const { rows } = await db.query('SELECT user_id FROM subscriptions WHERE stripe_customer_id = $1', [customer]);
    if (rows[0]) return rows[0].user_id;
  }
  return null;
}

/**
 * Stores [sub] (an id, or an object that is re-read from Stripe first) on its owner's row.
 * `event` ({ source, key, type }) is added to the audit trail when something was stored.
 * @returns {Promise<{handled: boolean, reason?: string, userId?: string}>}
 */
export async function syncStripeSubscription(subOrId, event = null) {
  const sub = await stripeCall((s) => s.subscriptions.retrieve(idOf(subOrId)));
  const outcome = await tx(async (db) => {
    const userId = await ownerOf(db, sub);
    if (!userId) return { handled: false, reason: 'unknown_user' };
    const state = deriveStripeState(sub);
    if (!state) return { handled: false, reason: 'not_active_yet' };

    const row = await lockRow(db, userId);
    const bound = await db.query(
      'SELECT user_id FROM subscriptions WHERE original_transaction_id = $1 AND user_id <> $2',
      [sub.id, userId],
    );
    if (bound.rowCount) return { handled: false, reason: 'belongs_to_another_account' };

    const live = LIVE.includes(sub.status);
    const sameChain = row.original_transaction_id === sub.id;
    const paid = hasPaidAccess(row);
    // Someone is already covered another way (App Store, a support grant, another card subscription).
    if (!sameChain && paid && live) return { handled: false, reason: 'already_subscribed', duplicate: true, userId };
    // An old subscription's late "ended" event must not undo what replaced it.
    if (!sameChain && !live && row.original_transaction_id) return { handled: false, reason: 'old_chain' };
    if (row.environment === 'admin' && paid && !live) return { handled: false, reason: 'admin_grant' };

    await writeState(db, userId, state, new Date(0));
    // Re-reading Stripe makes applying an event twice harmless, so this is only the audit trail.
    if (event) await recordEvent(db, userId, event.source, event.key, event.type, null, sub.id);
    const customer = idOf(sub.customer);
    if (customer) {
      await db.query('UPDATE subscriptions SET stripe_customer_id = $2 WHERE user_id = $1', [userId, customer]);
    }
    return { handled: true, userId };
  });

  if (outcome.duplicate && LIVE.includes(sub.status)) {
    // The person paid twice (two checkouts open at once): stop the second one billing.
    await stripeCall((s) => s.subscriptions.cancel(sub.id)).catch(() => {});
    await query(
      `INSERT INTO subscription_events (user_id, source, event_key, type, original_transaction_id)
       VALUES ($1,'stripe',$2,'DUPLICATE_CANCELLED',$3) ON CONFLICT DO NOTHING`,
      [outcome.userId, `dup:${sub.id}`, sub.id],
    );
  }
  return outcome;
}

// ───────── What a signed-in user can do ─────────

async function readRow(userId) {
  await query('INSERT INTO subscriptions (user_id) VALUES ($1) ON CONFLICT DO NOTHING', [userId]);
  const { rows } = await query('SELECT * FROM subscriptions WHERE user_id = $1', [userId]);
  return rows[0];
}

/** Return URLs must stay on an origin the server is willing to talk to. */
export function returnBase(returnUrl, fallbackBase) {
  let base = `${fallbackBase}/billing/return`;
  if (typeof returnUrl === 'string' && returnUrl.length < 500) {
    try {
      const u = new URL(returnUrl);
      const allowed = config.corsOrigins.includes('*') || config.corsOrigins.includes(u.origin);
      if (['http:', 'https:'].includes(u.protocol) && allowed) {
        u.hash = '';
        u.searchParams.delete('checkout');
        u.searchParams.delete('session_id');
        base = u.toString();
      }
    } catch {
      // fall back to the server's own page
    }
  }
  return base;
}

export function checkoutUrls(returnUrl, fallbackBase) {
  const base = returnBase(returnUrl, fallbackBase);
  const sep = base.includes('?') ? '&' : '?';
  return {
    success: `${base}${sep}checkout=success&session_id={CHECKOUT_SESSION_ID}`,
    cancel: `${base}${sep}checkout=cancel`,
  };
}

async function customerFor(user, row) {
  if (row.stripe_customer_id) return row.stripe_customer_id;
  const customer = await stripeCall((s) =>
    s.customers.create({ email: user.email, name: user.name ?? undefined, metadata: { userId: user.id } }),
  );
  await query('UPDATE subscriptions SET stripe_customer_id = $2 WHERE user_id = $1', [user.id, customer.id]);
  return customer.id;
}

/**
 * Starts paying for [plan]. A new subscriber gets a hosted Stripe Checkout page (`{ url }`);
 * someone already paying by card is moved to the new plan on the spot, prorated (`{ updated }`).
 */
export async function startCheckout(user, { plan, billing, returnUrl, fallbackBase }) {
  const productId = productIdFor(plan, billing);
  const row = await readRow(user.id);

  if (hasPaidAccess(row)) {
    if (row.provider !== 'stripe') {
      throw new HttpError(
        409,
        row.environment === 'admin'
          ? 'Your plan was set by StudyBuddy support, so it can’t be changed here.'
          : 'You already subscribe through the App Store. Change or cancel it there.',
        'subscribed_elsewhere',
      );
    }
    return { updated: true, view: await changeStripePlan(user, row, productId) };
  }

  const urls = checkoutUrls(returnUrl, fallbackBase);
  const customer = await customerFor(user, row);
  const session = await stripeCall(async (s) =>
    s.checkout.sessions.create({
      mode: 'subscription',
      customer,
      client_reference_id: user.id,
      line_items: [{ price: await priceIdFor(s, productId), quantity: 1 }],
      success_url: urls.success,
      cancel_url: urls.cancel,
      allow_promotion_codes: true,
      metadata: { userId: user.id, productId },
      subscription_data: { metadata: { userId: user.id, productId } },
    }),
  );
  await recordEvent({ query }, user.id, 'stripe', `checkout:${session.id}`, 'CHECKOUT_STARTED', productId);
  return { updated: false, url: session.url, sessionId: session.id };
}

async function changeStripePlan(user, row, productId) {
  const current = await stripeCall((s) => s.subscriptions.retrieve(row.original_transaction_id));
  const item = current.items.data[0];
  const sameProduct = item.price.lookup_key === productId;
  const scheduledToEnd = Boolean(current.cancel_at_period_end || current.cancel_at);
  if (sameProduct && !scheduledToEnd) {
    throw new HttpError(409, 'You are already on that plan.', 'already_on_plan');
  }
  const updated = await stripeCall(async (s) =>
    s.subscriptions.update(current.id, {
      cancel_at_period_end: false,
      ...(sameProduct
        ? {}
        : {
            items: [{ id: item.id, price: await priceIdFor(s, productId) }],
            proration_behavior: 'create_prorations',
            metadata: { ...current.metadata, productId },
          }),
    }),
  );
  await syncStripeSubscription(updated, {
    source: 'stripe',
    key: `change:${randomUUID()}`,
    type: sameProduct ? 'SUBSCRIPTION_RESUMED' : 'SUBSCRIPTION_CHANGED',
  });
  return getView(user.id, user.email);
}

/** The person came back from Stripe Checkout: confirm the session and apply what they bought. */
export async function confirmCheckout(user, sessionId) {
  if (typeof sessionId !== 'string' || !/^cs_[A-Za-z0-9_]{8,200}$/.test(sessionId)) {
    throw new HttpError(400, 'That checkout link is not valid.', 'invalid_field');
  }
  const session = await stripeCall((s) => s.checkout.sessions.retrieve(sessionId));
  if (session.client_reference_id !== user.id) {
    throw new HttpError(403, 'That checkout belongs to a different account.', 'purchase_belongs_to_another_account');
  }
  let checkout = session.status === 'complete' ? 'complete' : session.status === 'expired' ? 'expired' : 'open';
  if (checkout === 'complete') {
    const subId = idOf(session.subscription);
    if (!subId || !['paid', 'no_payment_required'].includes(session.payment_status)) {
      checkout = 'open'; // e.g. a delayed payment method that hasn't cleared
    } else {
      await syncStripeSubscription(subId, {
        source: 'stripe',
        key: `confirm:${session.id}`,
        type: 'CHECKOUT_CONFIRMED',
      });
    }
  }
  return { ...(await getView(user.id, user.email)), checkout };
}

async function activeStripeRow(userId) {
  const row = await readRow(userId);
  if (row.provider !== 'stripe' || !row.original_transaction_id) {
    throw new HttpError(409, 'You don’t have a card subscription to change.', 'no_stripe_subscription');
  }
  return row;
}

/** Turns renewal off (access continues to the end of the paid period) or back on. */
export async function setStripeAutoRenew(user, renew) {
  const row = await activeStripeRow(user.id);
  if (!hasPaidAccess(row)) throw new HttpError(409, 'That subscription has already ended.', 'no_stripe_subscription');
  const updated = await stripeCall((s) =>
    s.subscriptions.update(row.original_transaction_id, { cancel_at_period_end: !renew }),
  );
  await syncStripeSubscription(updated, {
    source: 'stripe',
    key: `renew:${randomUUID()}`,
    type: renew ? 'SUBSCRIPTION_RESUMED' : 'SUBSCRIPTION_CANCEL_SCHEDULED',
  });
  return getView(user.id, user.email);
}

/** Stripe's hosted page for the card on file and invoices. */
export async function billingPortalUrl(user, returnUrl, fallbackBase) {
  const row = await readRow(user.id);
  if (!row.stripe_customer_id) {
    throw new HttpError(409, 'You don’t have a card subscription to manage.', 'no_stripe_subscription');
  }
  const back = returnBase(returnUrl, fallbackBase);
  const session = await stripeCall((s) =>
    s.billingPortal.sessions.create({ customer: row.stripe_customer_id, return_url: back }),
  );
  return session.url;
}

/** Best effort when an account is deleted: stop the card subscription so nobody keeps being billed. */
export async function cancelStripeForUser(userId) {
  try {
    const { rows } = await query(
      "SELECT original_transaction_id FROM subscriptions WHERE user_id = $1 AND provider = 'stripe'",
      [userId],
    );
    const id = rows[0]?.original_transaction_id;
    if (id) await stripeCall((s) => s.subscriptions.cancel(id));
  } catch (e) {
    console.error('[stripe] could not cancel the subscription of a deleted account:', e.message);
  }
}

// ───────── Webhook ─────────

const SUBSCRIPTION_EVENTS = new Set([
  'customer.subscription.created',
  'customer.subscription.updated',
  'customer.subscription.deleted',
  'customer.subscription.paused',
  'customer.subscription.resumed',
]);

/**
 * A card payment was refunded (fully or partly). Access is not changed here: Stripe follows a refund that
 * should end the plan with its own customer.subscription.* event. This only records it for the Revenue page.
 */
async function recordRefund(event, charge) {
  const customer = idOf(charge?.customer);
  if (!customer) return { handled: false, reason: 'ignored' };
  const { rows } = await query('SELECT user_id FROM subscriptions WHERE stripe_customer_id = $1', [customer]);
  const userId = rows[0]?.user_id ?? null;
  // amount_refunded is the charge's running total; previous_attributes has the total before this refund, so the
  // row stores only what this refund gave back and the Revenue page can add rows up.
  const total = Number.isInteger(charge.amount_refunded) ? charge.amount_refunded : null;
  const before = event.data?.previous_attributes?.amount_refunded;
  const amount = total === null ? null : total - (Number.isInteger(before) ? before : 0);
  await query(
    `INSERT INTO subscription_events (user_id, source, event_key, type, subtype, original_transaction_id, amount_cents, currency)
     VALUES ($1,'stripe_event',$2,'charge.refunded',$3,$4,$5,$6) ON CONFLICT (source, event_key) DO NOTHING`,
    [
      userId,
      event.id,
      charge.refunded ? 'FULL' : 'PARTIAL',
      idOf(charge.invoice?.subscription) ?? null,
      amount,
      typeof charge.currency === 'string' ? charge.currency.slice(0, 8) : null,
    ],
  );
  return { handled: Boolean(userId), reason: userId ? undefined : 'unknown_user', userId };
}

/** Applies one verified Stripe event. Unknown event types are acknowledged and ignored. */
export async function handleStripeEvent(event) {
  const obj = event.data?.object;
  if (event.type === 'charge.refunded') return recordRefund(event, obj);
  let subscription = null;
  if (SUBSCRIPTION_EVENTS.has(event.type)) subscription = obj?.id;
  else if (event.type === 'checkout.session.completed') subscription = idOf(obj?.subscription);
  else if (event.type.startsWith('invoice.')) {
    subscription = idOf(obj?.subscription ?? obj?.parent?.subscription_details?.subscription);
  }
  if (!subscription) return { handled: false, reason: 'ignored' };
  return syncStripeSubscription(subscription, { source: 'stripe_event', key: event.id, type: event.type });
}
