// Subscription flow against the real database and a real signature check.
// Purchases are signed by a TEST-ONLY certificate chain (test/fixtures/apple) that the server is
// told to trust instead of Apple's roots; everything else (chain, OIDs, bundle id, environment,
// signature) is verified by the production code path.
import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';
import { after, before, describe, test } from 'node:test';
import { stashPlanOverrides } from "./helpers/plans.mjs";

process.env.APPLE_ROOT_CERTS_DIR = fileURLToPath(new URL('./fixtures/apple/roots/', import.meta.url));
process.env.APPLE_ENVIRONMENTS = 'Sandbox';

const { createApp } = await import('./helpers/app.mjs');
const { pool } = await import('../src/lib/db.js');
const { trialKey } = await import('../src/lib/subscriptions.js');
const apple = await import('./helpers/apple-signer.js');
const { DAY, MAX, PRO } = apple;

const stamp = Date.now();
const password = 'correct horse battery';
const emails = [];
let base;
let server;
let n = 0;

async function call(method, path, body, token) {
  const res = await fetch(base + path, {
    method,
    headers: {
      'content-type': 'application/json',
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: res.status, data: await res.json().catch(() => ({})) };
}

/** Registers and verifies a throwaway student; returns helpers bound to that account. */
async function newUser(email = `sbsub.${stamp}.${++n}@studybuddy.test`) {
  emails.push(email);
  const reg = await call('POST', '/api/auth/register', { email, password, name: 'Sub Tester', role: 'student' });
  assert.equal(reg.status, 201);
  const ok = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  assert.equal(ok.status, 200);
  const token = ok.data.accessToken;
  const user = {
    email,
    id: ok.data.user.id,
    get: (path, body) => call('GET', path, body, token),
    post: (path, body) => call('POST', path, body, token),
    put: (path, body) => call('PUT', path, body, token),
    view: async () => (await call('GET', '/api/subscription', undefined, token)).data,
  };
  user.token = (await user.view()).appAccountToken;
  return user;
}

const row = async (userId) =>
  (await pool.query('SELECT * FROM subscriptions WHERE user_id = $1', [userId])).rows[0];

const reserveBody = (o = {}) => ({
  questionCount: 5,
  difficulty: 2,
  files: [{ kind: 'pdf', bytes: 1024 * 1024 }],
  ...o,
});

let restorePlans;

before(async () => {
  restorePlans = await stashPlanOverrides();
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
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('access control', () => {
  test('subscription routes need a signed-in user', async () => {
    assert.equal((await call('GET', '/api/subscription')).status, 401);
    assert.equal((await call('POST', '/api/subscription/trial')).status, 401);
    assert.equal((await call('POST', '/api/subscription/usage/reserve', reserveBody())).status, 401);
  });

  test('the webhook rejects anything Apple did not sign', async () => {
    assert.equal((await call('POST', '/api/apple/notifications', {})).status, 400);
    assert.equal((await call('POST', '/api/apple/notifications', { signedPayload: 'a.b.c' })).status, 400);
    const forged = apple.signUntrusted({
      notificationType: 'DID_RENEW',
      notificationUUID: 'x',
      signedDate: Date.now(),
      data: { environment: 'Sandbox', bundleId: apple.BUNDLE_ID },
    });
    assert.equal((await call('POST', '/api/apple/notifications', { signedPayload: forged })).status, 400);
  });
});

describe('free plan and trial', () => {
  let u;
  before(async () => (u = await newUser()));

  test('a new account starts on Free and is trial-eligible', async () => {
    const v = await u.view();
    assert.equal(v.plan, 'free');
    assert.equal(v.status, 'free');
    assert.equal(v.trial.eligible, true);
    assert.equal(v.trial.active, false);
    assert.equal(v.limits.aiQuizzesPerMonth, 3);
    assert.equal(v.usage.used, 0);
    assert.equal(v.catalog.plans.pro.priceUsdMonthly, 3);
    assert.equal(v.catalog.plans.max.priceUsdMonthly, 5);
  });

  test('bootstrap carries the subscription for other devices', async () => {
    const b = await u.get('/api/bootstrap');
    assert.equal(b.status, 200);
    assert.equal(b.data.subscription.plan, 'free');
    assert.equal(b.data.subscription.appAccountToken, u.token);
  });

  test('starting the trial unlocks premium limits for 3 days', async () => {
    const r = await u.post('/api/subscription/trial');
    assert.equal(r.status, 201);
    assert.equal(r.data.status, 'trial');
    assert.equal(r.data.plan, 'pro');
    assert.equal(r.data.trial.active, true);
    assert.equal(r.data.trial.daysLeft, 3);
    assert.equal(r.data.limits.maxQuestionsPerQuiz, 20);
    const span = new Date(r.data.trial.endsAt) - new Date(r.data.trial.startedAt);
    assert.equal(Math.round(span / DAY), 3);
    // Premium features work during the trial.
    const hard = await u.post('/api/subscription/usage/reserve', reserveBody({ questionCount: 20, difficulty: 3 }));
    assert.equal(hard.status, 201);
  });

  test('the trial can only be used once', async () => {
    const again = await u.post('/api/subscription/trial');
    assert.equal(again.status, 409);
    assert.equal(again.data.error.code, 'trial_not_eligible');
  });

  test('an expired trial falls back to Free and offers no second trial', async () => {
    await pool.query("UPDATE subscriptions SET trial_ends_at = now() - interval '1 minute' WHERE user_id = $1", [u.id]);
    const v = await u.view();
    assert.equal(v.plan, 'free');
    assert.equal(v.status, 'free');
    assert.equal(v.trial.expired, true);
    assert.equal(v.trial.eligible, false);
    assert.equal(v.limits.maxQuestionsPerQuiz, 10);
    const blocked = await u.post('/api/subscription/usage/reserve', reserveBody({ questionCount: 20 }));
    assert.equal(blocked.status, 402);
    assert.equal(blocked.data.error.code, 'plan_limit');
    assert.equal((await u.post('/api/subscription/trial')).status, 409);
  });

  test('cancelling the trial ends it immediately and does not refund the claim', async () => {
    const c = await newUser();
    assert.equal((await c.post('/api/subscription/trial/cancel')).status, 409);
    await c.post('/api/subscription/trial');
    const r = await c.post('/api/subscription/trial/cancel');
    assert.equal(r.status, 200);
    assert.equal(r.data.plan, 'free');
    assert.equal(r.data.trial.eligible, false);
    assert.equal((await c.post('/api/subscription/trial')).status, 409);
  });

  test('deleting the account and signing up again (or using an alias) does not reset the trial', async () => {
    const email = `sbsub.${stamp}.reuse@studybuddy.test`;
    const first = await newUser(email);
    assert.equal((await first.post('/api/subscription/trial')).status, 201);
    await pool.query('DELETE FROM users WHERE id = $1', [first.id]);
    const alias = await newUser(`sbsub.${stamp}.reuse+again@studybuddy.test`);
    assert.equal((await alias.view()).trial.eligible, false);
    assert.equal((await alias.post('/api/subscription/trial')).status, 409);
    await pool.query('DELETE FROM trial_claims WHERE email_hash = $1', [trialKey(alias.email)]);
  });
});

describe('Free plan limits', () => {
  let u;
  before(async () => (u = await newUser()));

  test('enforces question, difficulty, file-count and size caps', async () => {
    const cases = [
      reserveBody({ questionCount: 11 }),
      reserveBody({ difficulty: 3 }),
      reserveBody({ files: [{ kind: 'pdf', bytes: 1 }, { kind: 'image', bytes: 1 }] }),
      reserveBody({ files: [{ kind: 'pdf', bytes: 6 * 1024 * 1024 }] }),
      reserveBody({ files: [{ kind: 'image', bytes: 4 * 1024 * 1024 }] }),
    ];
    for (const body of cases) {
      const r = await u.post('/api/subscription/usage/reserve', body);
      assert.equal(r.status, 402, JSON.stringify(body));
      assert.equal(r.data.error.code, 'plan_limit');
    }
    assert.equal((await u.view()).usage.used, 0, 'rejected requests must not consume quota');
  });

  test('validates the request shape', async () => {
    assert.equal((await u.post('/api/subscription/usage/reserve', reserveBody({ questionCount: 'x' }))).status, 400);
    assert.equal((await u.post('/api/subscription/usage/reserve', reserveBody({ files: [] }))).status, 400);
  });

  test('regenerating (no files) is a paid feature', async () => {
    const r = await u.post('/api/subscription/usage/reserve', reserveBody({ files: [], regenerate: true }));
    assert.equal(r.status, 402);
    assert.equal(r.data.error.code, 'plan_limit');
    assert.equal((await u.view()).usage.used, 0);
  });

  test('a question set is sized by its material: no per-quiz cap, still one generation', async () => {
    const s = await newUser();
    const big = await s.post('/api/subscription/usage/reserve', reserveBody({ questionCount: 120, kind: 'set' }));
    assert.equal(big.status, 201);
    assert.equal(big.data.used, 1);
    // Teacher-style topic sets carry no files.
    const topic = await s.post('/api/subscription/usage/reserve', reserveBody({ questionCount: 40, kind: 'set', files: [] }));
    assert.equal(topic.status, 201);
    // Plan caps other than the question count still apply.
    const hard = await s.post('/api/subscription/usage/reserve', reserveBody({ kind: 'set', difficulty: 3 }));
    assert.equal(hard.status, 402);
    const plain = await s.post('/api/subscription/usage/reserve', reserveBody({ questionCount: 120 }));
    assert.equal(plain.status, 402);
    assert.equal((await s.view()).usage.used, 2);
  });

  test('allows exactly the monthly quota, then blocks; releasing gives one back', async () => {
    const ids = [];
    for (let i = 0; i < 3; i++) {
      const r = await u.post('/api/subscription/usage/reserve', reserveBody());
      assert.equal(r.status, 201);
      assert.equal(r.data.used, i + 1);
      ids.push(r.data.reservationId);
    }
    const over = await u.post('/api/subscription/usage/reserve', reserveBody());
    assert.equal(over.status, 402);
    assert.equal(over.data.error.code, 'quota_exceeded');

    const rel = await u.post(`/api/subscription/usage/${ids[0]}/release`);
    assert.equal(rel.data.released, true);
    assert.equal((await u.post(`/api/subscription/usage/${ids[0]}/release`)).data.released, false);
    assert.equal((await u.view()).usage.used, 2);
    assert.equal((await u.post('/api/subscription/usage/reserve', reserveBody())).status, 201);
  });

  test("one user cannot release another user's reservation", async () => {
    const other = await newUser();
    const r = await other.post('/api/subscription/usage/reserve', reserveBody());
    const steal = await u.post(`/api/subscription/usage/${r.data.reservationId}/release`);
    assert.equal(steal.data.released, false);
    assert.equal((await other.view()).usage.used, 1);
  });

  test('caps saved quizzes at 5 but still lets existing ones be edited', async () => {
    const q = (title) => ({ title, difficulty: 2, questions: [], sourceNames: [] });
    for (let i = 1; i <= 5; i++) assert.equal((await u.put(`/api/quizzes/q${i}`, q(`Quiz ${i}`))).status, 200);
    const sixth = await u.put('/api/quizzes/q6', q('Quiz 6'));
    assert.equal(sixth.status, 402);
    assert.equal(sixth.data.error.code, 'plan_limit');
    assert.equal((await u.put('/api/quizzes/q1', q('Renamed'))).status, 200);
  });

  test("caps library items at 10, keeps each item's text, and still lets existing ones be edited", async () => {
    const d = (title, content = '') => ({ title, subject: 'Physics', pages: 1, kind: 'note', summary: 's', content, topics: [] });
    const first = await u.put('/api/docs/d1', d('Doc 1', 'Waves carry energy.'));
    assert.equal(first.status, 200);
    assert.equal(first.data.content, 'Waves carry energy.');
    for (let i = 2; i <= 10; i++) assert.equal((await u.put(`/api/docs/d${i}`, d(`Doc ${i}`))).status, 200);
    const eleventh = await u.put('/api/docs/d11', d('Doc 11'));
    assert.equal(eleventh.status, 402);
    assert.equal(eleventh.data.error.code, 'plan_limit');
    assert.equal((await u.put('/api/docs/d1', d('Renamed'))).status, 200);
    assert.equal((await u.put('/api/docs/d1', d('Too long', 'x'.repeat(12_001)))).status, 400);
  });
});

describe('Apple purchases', () => {
  let u;
  let token;
  before(async () => {
    u = await newUser();
    token = u.token;
  });
  const verify = (txn, renewal) =>
    u.post('/api/subscription/apple/verify', {
      signedTransaction: apple.sign(txn),
      signedRenewalInfo: renewal ? apple.sign(renewal) : undefined,
    });

  test('rejects forged, tampered and mismatched purchases', async () => {
    const good = apple.transaction({ appAccountToken: token });
    const forged = await u.post('/api/subscription/apple/verify', { signedTransaction: apple.signUntrusted(good) });
    assert.equal(forged.status, 400);
    assert.equal(forged.data.error.code, 'invalid_receipt');

    const [h, p, s] = apple.sign(good).split('.');
    const payload = JSON.parse(Buffer.from(p, 'base64url'));
    payload.productId = MAX;
    const tampered = [h, Buffer.from(JSON.stringify(payload)).toString('base64url'), s].join('.');
    assert.equal((await u.post('/api/subscription/apple/verify', { signedTransaction: tampered })).status, 400);

    assert.equal((await verify(apple.transaction({ bundleId: 'com.someone.else', appAccountToken: token }))).status, 400);
    assert.equal((await verify(apple.transaction({ environment: 'Production', appAccountToken: token }))).status, 400);
    assert.equal((await verify(apple.transaction({ productId: 'com.studybuddy.studybuddy.gold', appAccountToken: token }))).data.error.code, 'unknown_product');
    assert.equal((await u.post('/api/subscription/apple/verify', {})).status, 400);
    assert.equal((await u.view()).plan, 'free', 'nothing above may grant access');
  });

  test('a genuine Starter purchase unlocks Starter limits', async () => {
    const r = await verify(apple.transaction({ appAccountToken: token }), apple.renewalInfo());
    assert.equal(r.status, 200);
    assert.equal(r.data.plan, 'pro');
    assert.equal(r.data.status, 'active');
    assert.equal(r.data.subscription.autoRenew, true);
    assert.equal(r.data.limits.maxQuestionsPerQuiz, 20);
    assert.equal(r.data.limits.adFree, true);
    assert.equal(r.data.limits.priorityAi, false);
    assert.equal(r.data.trial.eligible, false, 'paying customers do not get the trial');
    const hard = await u.post('/api/subscription/usage/reserve', reserveBody({ questionCount: 20, difficulty: 3 }));
    assert.equal(hard.status, 201);
    const tooMany = await u.post('/api/subscription/usage/reserve', reserveBody({ questionCount: 21 }));
    assert.equal(tooMany.status, 402);
    const again = await u.post('/api/subscription/usage/reserve', reserveBody({ files: [], regenerate: true }));
    assert.equal(again.status, 201, 'Pro may regenerate from kept material');
  });

  test('the same purchase cannot be claimed by another account', async () => {
    const thief = await newUser();
    const r = await thief.post('/api/subscription/apple/verify', {
      signedTransaction: apple.sign(apple.transaction({ appAccountToken: token })),
    });
    assert.equal(r.status, 409);
    assert.equal(r.data.error.code, 'purchase_belongs_to_another_account');
    // Even without the token, the original transaction is already linked.
    const r2 = await thief.post('/api/subscription/apple/verify', {
      signedTransaction: apple.sign(apple.transaction({})),
    });
    assert.equal(r2.status, 409);
    assert.equal((await thief.view()).plan, 'free');
  });

  test('a purchase made for another account token is refused', async () => {
    const other = await newUser();
    const r = await other.post('/api/subscription/apple/verify', {
      signedTransaction: apple.sign(apple.transaction({ originalTransactionId: '900000000777', appAccountToken: token })),
    });
    assert.equal(r.status, 409);
  });

  test('restore on another device re-applies the purchase and never downgrades', async () => {
    const now = Date.now();
    const stale = apple.transaction({ expiresDate: now - 20 * DAY, purchaseDate: now - 50 * DAY, appAccountToken: token });
    const current = await row(u.id);
    const r = await u.post('/api/subscription/apple/restore', {
      signedTransactions: [apple.sign(stale)],
    });
    assert.equal(r.status, 200);
    assert.equal(r.data.plan, 'pro', 'an older renewal must not overwrite the current period');
    assert.equal(new Date(r.data.subscription.expiresAt).getTime(), new Date(current.access_until).getTime());

    // A fresh account on a new device restoring after the original was lost.
    await pool.query('DELETE FROM subscriptions WHERE user_id = $1', [u.id]);
    const restored = await u.post('/api/subscription/apple/restore', {
      signedTransactions: [apple.sign(apple.transaction({ appAccountToken: token }))],
    });
    assert.equal(restored.status, 200);
    assert.equal(restored.data.plan, 'pro');
    assert.equal((await u.post('/api/subscription/apple/restore', { signedTransactions: 'nope' })).status, 400);
  });

  test('a restore with nothing active leaves the account on Free', async () => {
    const e = await newUser();
    const expired = apple.transaction({
      originalTransactionId: '900000000555',
      purchaseDate: Date.now() - 40 * DAY,
      expiresDate: Date.now() - 10 * DAY,
      appAccountToken: e.token,
    });
    const r = await e.post('/api/subscription/apple/restore', { signedTransactions: [apple.sign(expired)] });
    assert.equal(r.status, 200);
    assert.equal(r.data.plan, 'free');
    assert.equal(r.data.status, 'expired');
  });

  test('yearly products grant the same plan and report the billing period', async () => {
    const y = await newUser();
    const cat = (await y.view()).catalog.plans;
    assert.equal(cat.pro.priceUsdYearly, 30);
    assert.equal(cat.max.productIdYearly, apple.MAX_YEARLY);
    const r = await y.post('/api/subscription/apple/verify', {
      signedTransaction: apple.sign(
        apple.transaction({
          originalTransactionId: `yearly-${stamp}`,
          productId: apple.PRO_YEARLY,
          appAccountToken: y.token,
          expiresDate: Date.now() + 365 * DAY,
        }),
      ),
    });
    assert.equal(r.status, 200);
    assert.equal(r.data.plan, 'pro');
    assert.equal(r.data.subscription.billing, 'yearly');
    assert.equal(r.data.subscription.productId, apple.PRO_YEARLY);
    assert.equal(r.data.limits.aiQuizzesPerMonth, 60);
  });
});

describe('subscription lifecycle (App Store Server Notifications V2)', () => {
  let u;
  let orig;
  let t0;
  const send = (o) => call('POST', '/api/apple/notifications', { signedPayload: apple.notification(o) });
  // Strictly increasing signedDate so ordering is deterministic.
  let clock = 0;
  const tick = () => (clock += 1000);

  before(async () => {
    u = await newUser();
    orig = '900000000900';
    t0 = Date.now();
    clock = t0 + 1000;
    const r = await u.post('/api/subscription/apple/verify', {
      signedTransaction: apple.sign(
        apple.transaction({ originalTransactionId: orig, productId: MAX, appAccountToken: u.token, signedDate: t0 }),
      ),
    });
    assert.equal(r.data.plan, 'max');
    assert.equal(r.data.limits.priorityAi, true);
    assert.equal(r.data.limits.aiQuizzesPerMonth, 600);
  });

  const txn = (o = {}) =>
    apple.transaction({ originalTransactionId: orig, productId: MAX, appAccountToken: u.token, ...o });

  test('turning off auto-renew keeps access until the period ends (cancelled)', async () => {
    const r = await send({
      type: 'DID_CHANGE_RENEWAL_STATUS',
      subtype: 'AUTO_RENEW_DISABLED',
      txn: txn({ signedDate: tick() }),
      renewal: apple.renewalInfo({ originalTransactionId: orig, productId: MAX, autoRenewStatus: 0 }),
      signedDate: tick(),
    });
    assert.equal(r.status, 200);
    assert.equal(r.data.handled, true);
    const v = await u.view();
    assert.equal(v.status, 'cancelled');
    assert.equal(v.plan, 'max');
    assert.equal(v.subscription.autoRenew, false);
  });

  test('duplicate deliveries are ignored', async () => {
    const payload = apple.notification({ type: 'DID_CHANGE_RENEWAL_STATUS', uuid: 'dup-1', txn: txn(), signedDate: tick() });
    assert.equal((await call('POST', '/api/apple/notifications', { signedPayload: payload })).data.handled, true);
    const again = await call('POST', '/api/apple/notifications', { signedPayload: payload });
    assert.equal(again.status, 200);
    assert.equal(again.data.reason, 'duplicate');
  });

  test('re-enabling auto-renew and a scheduled downgrade are tracked', async () => {
    await send({
      type: 'DID_CHANGE_RENEWAL_PREF',
      subtype: 'DOWNGRADE',
      txn: txn(),
      renewal: apple.renewalInfo({ originalTransactionId: orig, productId: MAX, autoRenewProductId: PRO }),
      signedDate: tick(),
    });
    const v = await u.view();
    assert.equal(v.status, 'active');
    assert.equal(v.plan, 'max', 'a downgrade only takes effect at renewal');
    assert.equal(v.subscription.pendingPlan, 'pro');
  });

  test('renewal extends access and applies the pending downgrade', async () => {
    const next = Date.now() + 60 * DAY;
    await send({
      type: 'DID_RENEW',
      txn: txn({ productId: PRO, expiresDate: next, signedDate: tick() }),
      renewal: apple.renewalInfo({ originalTransactionId: orig, productId: PRO }),
      signedDate: tick(),
    });
    const v = await u.view();
    assert.equal(v.plan, 'pro');
    assert.equal(v.subscription.pendingPlan, null);
    assert.equal(new Date(v.subscription.expiresAt).getTime(), next);
    assert.equal(v.limits.maxQuestionsPerQuiz, 20);
  });

  test('an upgrade takes effect immediately', async () => {
    await send({
      type: 'DID_CHANGE_RENEWAL_PREF',
      subtype: 'UPGRADE',
      txn: txn({ productId: MAX, expiresDate: Date.now() + 30 * DAY, signedDate: tick() }),
      renewal: apple.renewalInfo({ originalTransactionId: orig, productId: MAX }),
      signedDate: tick(),
    });
    const v = await u.view();
    assert.equal(v.plan, 'max');
    assert.equal(v.limits.maxQuestionsPerQuiz, 30);
  });

  test('a failed payment keeps access during the grace period, then removes it', async () => {
    const ended = Date.now() - 1000;
    const failing = txn({ expiresDate: ended, signedDate: tick() });
    await send({
      type: 'DID_FAIL_TO_RENEW',
      subtype: 'GRACE_PERIOD',
      txn: failing,
      renewal: apple.renewalInfo({
        originalTransactionId: orig,
        productId: MAX,
        isInBillingRetryPeriod: true,
        gracePeriodExpiresDate: Date.now() + 5 * DAY,
      }),
      signedDate: tick(),
    });
    let v = await u.view();
    assert.equal(v.status, 'grace');
    assert.equal(v.plan, 'max');

    await send({ type: 'GRACE_PERIOD_EXPIRED', txn: failing, signedDate: tick() });
    v = await u.view();
    assert.equal(v.status, 'billing_retry');
    assert.equal(v.plan, 'free');
    assert.equal(v.limits.maxQuestionsPerQuiz, 10);
    const blocked = await u.post('/api/subscription/usage/reserve', reserveBody({ questionCount: 25 }));
    assert.equal(blocked.status, 402);
  });

  test('recovering the payment restores access', async () => {
    await send({
      type: 'DID_RENEW',
      subtype: 'BILLING_RECOVERY',
      txn: txn({ expiresDate: Date.now() + 30 * DAY, signedDate: tick() }),
      renewal: apple.renewalInfo({ originalTransactionId: orig, productId: MAX }),
      signedDate: tick(),
    });
    const v = await u.view();
    assert.equal(v.status, 'active');
    assert.equal(v.plan, 'max');
  });

  test('out-of-order (older) notifications are ignored', async () => {
    const r = await send({
      type: 'EXPIRED',
      txn: txn({ expiresDate: Date.now() - DAY, signedDate: t0 - 1000 }),
      signedDate: t0 - 1000,
    });
    assert.equal(r.data.reason, 'stale');
    assert.equal((await u.view()).plan, 'max');
  });

  test('expiry removes paid access', async () => {
    await send({
      type: 'EXPIRED',
      subtype: 'VOLUNTARY',
      txn: txn({ expiresDate: Date.now() - 1000, signedDate: tick() }),
      signedDate: tick(),
    });
    const v = await u.view();
    assert.equal(v.status, 'expired');
    assert.equal(v.plan, 'free');
    assert.equal(v.subscription.lapsed, true);
    assert.equal(v.trial.eligible, false);
    assert.equal(v.limits.adFree, false);
  });

  test('resubscribing restores access; a refund removes it again', async () => {
    const back = await u.post('/api/subscription/apple/verify', {
      signedTransaction: apple.sign(
        txn({ productId: PRO, expiresDate: Date.now() + 30 * DAY, signedDate: tick(), appAccountToken: u.token }),
      ),
    });
    assert.equal(back.data.plan, 'pro');

    await send({
      type: 'REFUND',
      txn: txn({ productId: PRO, revocationDate: Date.now(), expiresDate: Date.now() + 29 * DAY, signedDate: tick() }),
      signedDate: tick(),
    });
    const v = await u.view();
    assert.equal(v.plan, 'free');
    assert.equal(v.status, 'revoked');
  });

  test('re-subscribing after turning auto-renew off switches it back on', async () => {
    const w = await newUser();
    const first = { originalTransactionId: '900000000777', appAccountToken: w.token };
    await w.post('/api/subscription/apple/verify', { signedTransaction: apple.sign(apple.transaction(first)) });
    await pool.query('UPDATE subscriptions SET auto_renew = false WHERE user_id = $1', [w.id]);
    assert.equal((await w.view()).status, 'cancelled');

    // A different live transaction (a new purchase) with no renewal info attached.
    await w.post('/api/subscription/apple/verify', {
      signedTransaction: apple.sign(apple.transaction({ ...first, expiresDate: Date.now() + 31 * DAY })),
    });
    const v = await w.view();
    assert.equal(v.status, 'active');
    assert.equal(v.subscription.autoRenew, true);

    // Re-sending the very same transaction (a restore) must not change anything.
    await pool.query('UPDATE subscriptions SET auto_renew = false WHERE user_id = $1', [w.id]);
    const same = await pool.query('SELECT latest_transaction_id FROM subscriptions WHERE user_id = $1', [w.id]);
    await w.post('/api/subscription/apple/verify', {
      signedTransaction: apple.sign(
        apple.transaction({ ...first, transactionId: same.rows[0].latest_transaction_id, expiresDate: Date.now() + 31 * DAY }),
      ),
    });
    assert.equal((await w.view()).subscription.autoRenew, false);
  });

  test('notifications for purchases we have not seen yet are accepted and left for the device', async () => {
    const r = await send({
      type: 'SUBSCRIBED',
      txn: apple.transaction({ originalTransactionId: '900000000999', appAccountToken: undefined }),
    });
    assert.equal(r.status, 200);
    assert.equal(r.data.reason, 'unknown_user');
  });

  test('access also lapses by the clock alone, with no webhook', async () => {
    const w = await newUser();
    await w.post('/api/subscription/apple/verify', {
      signedTransaction: apple.sign(apple.transaction({ originalTransactionId: '900000000321', appAccountToken: w.token })),
    });
    assert.equal((await w.view()).plan, 'pro');
    await pool.query("UPDATE subscriptions SET access_until = now() - interval '1 second' WHERE user_id = $1", [w.id]);
    const v = await w.view();
    assert.equal(v.plan, 'free');
    assert.equal(v.status, 'expired');
    assert.equal((await w.post('/api/subscription/usage/reserve', reserveBody({ questionCount: 15 }))).status, 402);
  });
});
