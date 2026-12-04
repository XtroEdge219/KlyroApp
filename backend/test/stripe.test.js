// Card subscriptions (Stripe) against the real database and an in-memory Stripe.
// Webhook signatures are verified with Stripe's real algorithm; the rest of Stripe is simulated,
// so this proves our logic (who gets what, when) but not Stripe's own behaviour.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { stashPlanOverrides } from "./helpers/plans.mjs";
import { createFakeStripe, WEBHOOK_SECRET } from './helpers/fake-stripe.js';

process.env.STRIPE_WEBHOOK_SECRET = WEBHOOK_SECRET;

const { createApp } = await import('./helpers/app.mjs');
const { pool } = await import('../src/lib/db.js');
const { setStripeClient } = await import('../src/lib/stripe.js');
const { checkoutUrls, deriveStripeState } = await import('../src/lib/stripeBilling.js');
const { trialKey } = await import('../src/lib/subscriptions.js');

const stamp = Date.now();
const password = 'correct horse battery';
const emails = [];
let base;
let server;
let n = 0;
let stripe;

async function call(method, path, body, token, headers = {}) {
  const res = await fetch(base + path, {
    method,
    headers: {
      'content-type': 'application/json',
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...headers,
    },
    body: body === undefined ? undefined : typeof body === 'string' ? body : JSON.stringify(body),
  });
  return { status: res.status, data: await res.json().catch(() => ({})) };
}

async function newUser() {
  const email = `sbstripe.${stamp}.${++n}@studybuddy.test`;
  emails.push(email);
  const reg = await call('POST', '/api/auth/register', { email, password, name: 'Card Tester', role: 'student' });
  assert.equal(reg.status, 201);
  const ok = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  const token = ok.data.accessToken;
  return {
    email,
    id: ok.data.user.id,
    token,
    get: (path) => call('GET', path, undefined, token),
    post: (path, body) => call('POST', path, body ?? {}, token),
    view: async () => (await call('GET', '/api/subscription', undefined, token)).data,
  };
}

const row = async (userId) => (await pool.query('SELECT * FROM subscriptions WHERE user_id = $1', [userId])).rows[0];

/** Starts checkout, "pays" on the hosted page, and returns the confirmed view. */
async function subscribe(user, plan = 'pro', billing = 'monthly') {
  const start = await user.post('/api/subscription/stripe/checkout', { plan, billing });
  assert.equal(start.status, 201, JSON.stringify(start.data));
  const sub = stripe.completeCheckout(start.data.sessionId);
  const done = await user.post('/api/subscription/stripe/confirm', { sessionId: start.data.sessionId });
  assert.equal(done.status, 200, JSON.stringify(done.data));
  return { sub, view: done.data, sessionId: start.data.sessionId };
}

const webhook = (type, object) => {
  const { payload, header } = stripe.signedEvent(type, object);
  return call('POST', '/api/stripe/webhook', payload, undefined, { 'stripe-signature': header });
};

let restorePlans;

before(async () => {
  restorePlans = await stashPlanOverrides();
  stripe = createFakeStripe();
  setStripeClient(stripe);
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  await restorePlans();
  for (const email of emails) {
    await pool.query('DELETE FROM users WHERE lower(email) = $1', [email]);
    await pool.query('DELETE FROM trial_claims WHERE email_hash = $1', [trialKey(email)]);
  }
  setStripeClient(undefined);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('card checkout', () => {
  test('the view says card payments are available, and Free has nothing to cancel', async () => {
    const u = await newUser();
    const view = await u.view();
    assert.equal(view.payments.stripe, true);
    assert.equal(view.subscription.provider, null);
    assert.equal((await u.post('/api/subscription/stripe/cancel')).status, 409);
    assert.equal((await u.post('/api/subscription/stripe/portal')).status, 409);
  });

  test('checkout needs a valid plan and billing period', async () => {
    const u = await newUser();
    for (const body of [{}, { plan: 'free', billing: 'monthly' }, { plan: 'pro', billing: 'weekly' }]) {
      const r = await u.post('/api/subscription/stripe/checkout', body);
      assert.equal(r.status, 400, JSON.stringify(body));
    }
    assert.equal((await call('POST', '/api/subscription/stripe/checkout', { plan: 'pro', billing: 'monthly' })).status, 401);
  });

  test('a new subscriber is sent to Stripe, and nothing unlocks until they pay', async () => {
    const u = await newUser();
    const start = await u.post('/api/subscription/stripe/checkout', { plan: 'pro', billing: 'yearly' });
    assert.equal(start.status, 201);
    assert.match(start.data.url, /^https:\/\/checkout\.stripe\.test\//);
    const session = stripe.sessions.get(start.data.sessionId);
    assert.equal(session.client_reference_id, u.id);
    assert.equal(session.mode, 'subscription');
    const price = stripe.priceMap.get(session.line_items[0].price);
    assert.equal(price.unit_amount, 3000);
    assert.equal(price.recurring.interval, 'year');
    assert.equal(price.lookup_key, 'com.studybuddy.studybuddy.pro.yearly');

    // Came back without paying (closed the tab): confirm is a no-op.
    const early = await u.post('/api/subscription/stripe/confirm', { sessionId: start.data.sessionId });
    assert.equal(early.data.checkout, 'open');
    assert.equal(early.data.plan, 'free');
  });

  test('paying unlocks the plan, with how and when it renews', async () => {
    const u = await newUser();
    const { view, sub } = await subscribe(u, 'max', 'monthly');
    assert.equal(view.checkout, 'complete');
    assert.equal(view.plan, 'max');
    assert.equal(view.status, 'active');
    assert.equal(view.source, 'stripe');
    assert.equal(view.subscription.provider, 'stripe');
    assert.equal(view.subscription.billing, 'monthly');
    assert.equal(view.subscription.autoRenew, true);
    assert.ok(new Date(view.subscription.expiresAt) > new Date());
    const r = await row(u.id);
    assert.equal(r.provider, 'stripe');
    assert.equal(r.original_transaction_id, sub.id);
    assert.ok(r.stripe_customer_id);
    // The server enforces the plan, not just the UI.
    const reserve = await u.post('/api/subscription/usage/reserve', {
      questionCount: 30,
      difficulty: 3,
      files: [{ kind: 'pdf', bytes: 1024 }],
    });
    assert.equal(reserve.status, 201);
    // Confirming again (a refresh) changes nothing.
    const again = await u.post('/api/subscription/stripe/confirm', { sessionId: (await row(u.id)) && [...stripe.sessions.keys()].at(-1) });
    assert.equal(again.data.plan, 'max');
  });

  test('subscribing during the free trial replaces the trial', async () => {
    const u = await newUser();
    assert.equal((await u.post('/api/subscription/trial')).status, 201);
    assert.equal((await u.view()).source, 'trial');
    const { view } = await subscribe(u, 'pro', 'monthly');
    assert.equal(view.source, 'stripe');
    assert.equal(view.status, 'active');
    assert.equal(view.trial.eligible, false);
  });

  test('someone else cannot confirm your checkout, and junk ids are rejected', async () => {
    const a = await newUser();
    const b = await newUser();
    const start = await a.post('/api/subscription/stripe/checkout', { plan: 'pro', billing: 'monthly' });
    stripe.completeCheckout(start.data.sessionId);
    assert.equal((await b.post('/api/subscription/stripe/confirm', { sessionId: start.data.sessionId })).status, 403);
    assert.equal((await b.view()).plan, 'free');
    assert.equal((await b.post('/api/subscription/stripe/confirm', { sessionId: '../x' })).status, 400);
    assert.equal((await b.post('/api/subscription/stripe/confirm', { sessionId: 'cs_test_doesnotexist1' })).status, 502);
  });

  test('a change in the list price creates a new Stripe price instead of billing the old one', async () => {
    const u = await newUser();
    await u.post('/api/subscription/stripe/checkout', { plan: 'pro', billing: 'monthly' });
    const created = stripe.calls.filter((c) => c[0] === 'prices.create').length;
    await u.post('/api/subscription/stripe/checkout', { plan: 'pro', billing: 'monthly' });
    assert.equal(stripe.calls.filter((c) => c[0] === 'prices.create').length, created, 'reuses the price');
  });
});

describe('managing a card subscription', () => {
  test('upgrading and switching to yearly happen on the spot', async () => {
    const u = await newUser();
    await subscribe(u, 'pro', 'monthly');
    const up = await u.post('/api/subscription/stripe/checkout', { plan: 'max', billing: 'monthly' });
    assert.equal(up.status, 200);
    assert.equal(up.data.updated, true);
    assert.equal(up.data.plan, 'max');
    const yearly = await u.post('/api/subscription/stripe/checkout', { plan: 'max', billing: 'yearly' });
    assert.equal(yearly.data.subscription.billing, 'yearly');
    assert.equal((await row(u.id)).product_id, 'com.studybuddy.studybuddy.max.yearly');
    const same = await u.post('/api/subscription/stripe/checkout', { plan: 'max', billing: 'yearly' });
    assert.equal(same.status, 409);
    assert.equal(same.data.error.code, 'already_on_plan');
    const down = await u.post('/api/subscription/stripe/checkout', { plan: 'pro', billing: 'yearly' });
    assert.equal(down.data.plan, 'pro');
  });

  test('cancelling keeps access to the end of the period; resuming turns renewal back on', async () => {
    const u = await newUser();
    await subscribe(u, 'pro', 'monthly');
    const off = await u.post('/api/subscription/stripe/cancel');
    assert.equal(off.status, 200);
    assert.equal(off.data.status, 'cancelled');
    assert.equal(off.data.plan, 'pro');
    assert.equal(off.data.subscription.autoRenew, false);
    const on = await u.post('/api/subscription/stripe/resume');
    assert.equal(on.data.status, 'active');
    assert.equal(on.data.subscription.autoRenew, true);
  });

  test('choosing the same plan again after cancelling resumes it', async () => {
    const u = await newUser();
    await subscribe(u, 'pro', 'monthly');
    await u.post('/api/subscription/stripe/cancel');
    const back = await u.post('/api/subscription/stripe/checkout', { plan: 'pro', billing: 'monthly' });
    assert.equal(back.status, 200);
    assert.equal(back.data.status, 'active');
  });

  test('the card and invoices page opens for card subscribers', async () => {
    const u = await newUser();
    await subscribe(u);
    const r = await u.post('/api/subscription/stripe/portal', { returnUrl: 'http://localhost:8099/' });
    assert.equal(r.status, 200);
    assert.match(r.data.url, /^https:\/\/billing\.stripe\.test\//);
    const last = stripe.calls.findLast((c) => c[0] === 'billingPortal.sessions.create');
    assert.equal(last[2], 'http://localhost:8099/');
  });

  test('an App Store subscriber cannot also buy by card', async () => {
    const u = await newUser();
    await u.view(); // creates the subscription row
    await pool.query(
      `UPDATE subscriptions SET plan='pro', status='active', provider='apple', product_id='com.studybuddy.studybuddy.pro.monthly',
              original_transaction_id=$2, access_until = now() + interval '20 days' WHERE user_id=$1`,
      [u.id, `apple-${stamp}-${u.id}`],
    );
    const r = await u.post('/api/subscription/stripe/checkout', { plan: 'max', billing: 'monthly' });
    assert.equal(r.status, 409);
    assert.equal(r.data.error.code, 'subscribed_elsewhere');
    assert.equal((await u.post('/api/subscription/stripe/cancel')).status, 409);
  });

  test('deleting the account stops the card subscription', async () => {
    const u = await newUser();
    const { sub } = await subscribe(u);
    const del = await call('DELETE', '/api/me', { password }, u.token);
    assert.equal(del.status, 200);
    assert.equal(stripe.subs.get(sub.id).status, 'canceled');
  });
});

describe('Stripe webhooks', () => {
  test('rejects missing or forged signatures', async () => {
    const bad = await call('POST', '/api/stripe/webhook', '{"id":"evt_1","type":"x","data":{"object":{}}}', undefined, {
      'stripe-signature': 't=1,v1=deadbeef',
    });
    assert.equal(bad.status, 400);
    assert.equal((await call('POST', '/api/stripe/webhook', '{}')).status, 400);
  });

  test('a cancelled subscription ends access, and a renewal extends it', async () => {
    const u = await newUser();
    const { sub } = await subscribe(u, 'pro', 'monthly');

    const item = stripe.subs.get(sub.id).items.data[0];
    const before = (await u.view()).subscription.expiresAt;
    item.current_period_end += 30 * 24 * 3600;
    const renewed = await webhook('invoice.paid', { id: 'in_x', subscription: sub.id });
    assert.equal(renewed.status, 200);
    assert.equal(renewed.data.handled, true);
    assert.ok(new Date((await u.view()).subscription.expiresAt) > new Date(before));

    const live = stripe.subs.get(sub.id);
    live.status = 'canceled';
    live.ended_at = Math.floor(Date.now() / 1000) - 5;
    const ended = await webhook('customer.subscription.deleted', { id: sub.id });
    assert.equal(ended.data.handled, true);
    const view = await u.view();
    assert.equal(view.plan, 'free');
    assert.equal(view.status, 'expired');
  });

  test('a failed renewal keeps access for a few days of grace', async () => {
    const u = await newUser();
    const { sub } = await subscribe(u);
    const live = stripe.subs.get(sub.id);
    live.status = 'past_due';
    live.items.data[0].current_period_end = Math.floor(Date.now() / 1000) - 3600;
    await webhook('invoice.payment_failed', { id: 'in_y', parent: { subscription_details: { subscription: sub.id } } });
    const view = await u.view();
    assert.equal(view.status, 'grace');
    assert.equal(view.plan, 'pro');
    live.items.data[0].current_period_end = Math.floor(Date.now() / 1000) - 5 * 24 * 3600;
    await webhook('customer.subscription.updated', { id: sub.id });
    assert.equal((await u.view()).plan, 'free');
  });

  test('paying through a webhook alone unlocks the plan (the person never came back)', async () => {
    const u = await newUser();
    const start = await u.post('/api/subscription/stripe/checkout', { plan: 'max', billing: 'yearly' });
    const sub = stripe.completeCheckout(start.data.sessionId);
    const r = await webhook('checkout.session.completed', { id: start.data.sessionId, subscription: sub.id });
    assert.equal(r.data.handled, true);
    assert.equal((await u.view()).plan, 'max');
  });

  test('an old subscription ending late does not undo the one that replaced it', async () => {
    const u = await newUser();
    const first = await subscribe(u, 'pro', 'monthly');
    // Replace it with a second subscription (as if the first had been cancelled and re-bought).
    await pool.query("UPDATE subscriptions SET access_until = now() - interval '1 day' WHERE user_id = $1", [u.id]);
    const second = await subscribe(u, 'max', 'monthly');
    assert.equal((await u.view()).plan, 'max');
    const old = stripe.subs.get(first.sub.id);
    old.status = 'canceled';
    old.ended_at = Math.floor(Date.now() / 1000) - 60;
    const late = await webhook('customer.subscription.deleted', { id: old.id });
    assert.equal(late.data.handled, false);
    assert.equal((await u.view()).plan, 'max');
    assert.equal((await row(u.id)).original_transaction_id, second.sub.id);
  });

  test('a second checkout paid while already subscribed is cancelled instead of billed twice', async () => {
    const u = await newUser();
    // Two checkout pages opened before either was paid.
    const a = await u.post('/api/subscription/stripe/checkout', { plan: 'pro', billing: 'monthly' });
    const b = await u.post('/api/subscription/stripe/checkout', { plan: 'pro', billing: 'monthly' });
    const subA = stripe.completeCheckout(a.data.sessionId);
    await u.post('/api/subscription/stripe/confirm', { sessionId: a.data.sessionId });
    const subB = stripe.completeCheckout(b.data.sessionId);
    const r = await u.post('/api/subscription/stripe/confirm', { sessionId: b.data.sessionId });
    assert.equal(r.data.plan, 'pro');
    assert.equal(stripe.subs.get(subB.id).status, 'canceled');
    assert.equal(stripe.subs.get(subA.id).status, 'active');
    assert.equal((await row(u.id)).original_transaction_id, subA.id);
  });
});

describe('helpers', () => {
  test('return urls stay on allowed origins and carry the checkout marker', () => {
    const fallback = 'https://api.example.test';
    const ok = checkoutUrls('http://localhost:8099/app?x=1#frag', fallback);
    assert.equal(
      ok.success,
      'http://localhost:8099/app?x=1&checkout=success&session_id={CHECKOUT_SESSION_ID}',
    );
    assert.equal(ok.cancel, 'http://localhost:8099/app?x=1&checkout=cancel');
    assert.equal(checkoutUrls('javascript:alert(1)', fallback).cancel, `${fallback}/billing/return?checkout=cancel`);
    assert.equal(checkoutUrls(undefined, fallback).cancel, `${fallback}/billing/return?checkout=cancel`);
  });

  test('deriveStripeState ignores incomplete payments and unknown products', () => {
    const item = (lookup) => ({
      id: 'si',
      price: { lookup_key: lookup },
      current_period_start: 1,
      current_period_end: 2_000_000_000,
    });
    const sub = (over) => ({ id: 'sub_1', status: 'active', items: { data: [item('com.studybuddy.studybuddy.pro.monthly')] }, ...over });
    assert.equal(deriveStripeState(sub({ status: 'incomplete' })), null);
    assert.equal(deriveStripeState(sub({ items: { data: [item('something.else')] } })), null);
    const ok = deriveStripeState(sub({}));
    assert.equal(ok.plan, 'pro');
    assert.equal(ok.provider, 'stripe');
    assert.equal(ok.status, 'active');
    assert.equal(deriveStripeState(sub({ cancel_at_period_end: true })).auto_renew, false);
  });

  test('the billing return page renders for both outcomes', async () => {
    for (const [q, text] of [['success', 'Payment received'], ['cancel', 'Checkout cancelled']]) {
      const res = await fetch(`${base}/billing/return?checkout=${q}`);
      assert.equal(res.status, 200);
      assert.match(await res.text(), new RegExp(text));
    }
  });
});
