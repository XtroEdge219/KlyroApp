// Plan management in the admin panel: list, details, create, edit, archive, delete and the
// protections around them. Restores whatever plan overrides the database held before.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { resetLimits } from '../src/lib/ratelimit.js';
import { pool } from '../src/lib/db.js';
import { DEFAULT_CATALOG, PLANS, loadPlans, publicCatalog, trialOffered } from '../src/lib/plans.js';
import { hashPassword } from '../src/lib/security.js';
import { trialKey } from '../src/lib/subscriptions.js';

const tag = `pln${Date.now()}`;
const password = 'correct horse battery';
const planId = `t${Date.now().toString(36)}`.slice(0, 12); // unique custom plan id
let base;
let server;
let token;
let adminEmail;
let saved; // the plans row before the test, put back afterwards
const userEmails = [];

async function call(method, path, body, bearer = token) {
  const res = await fetch(`${base}/api/admin${path}`, {
    method,
    headers: { 'content-type': 'application/json', ...(bearer ? { authorization: `Bearer ${bearer}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: res.status, data: await res.json().catch(() => ({})) };
}

before(async () => {
  await resetLimits('admin-login:'); // DB-backed limiter: earlier runs would otherwise count against this one
  saved = (await pool.query("SELECT value, updated_at, updated_by FROM app_settings WHERE key = 'plans'")).rows[0] ?? null;
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
  adminEmail = `${tag}+admin@studybuddy.test`;
  await pool.query('INSERT INTO admins (email, password_hash, name) VALUES ($1, $2, $3)', [adminEmail, await hashPassword(password), 'Plan admin']);
  const login = await fetch(`${base}/api/admin/auth/login`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ email: adminEmail, password }),
  });
  token = (await login.json()).token;
});

after(async () => {
  if (saved) {
    await pool.query("UPDATE app_settings SET value = $1, updated_at = $2, updated_by = $3 WHERE key = 'plans'", [saved.value, saved.updated_at, saved.updated_by]);
  } else {
    await pool.query("DELETE FROM app_settings WHERE key = 'plans'");
  }
  await loadPlans();
  for (const email of userEmails) await pool.query('DELETE FROM trial_claims WHERE email_hash = $1', [trialKey(email)]);
  await pool.query('DELETE FROM users WHERE email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admin_audit_log WHERE admin_email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admins WHERE email LIKE $1', [`${tag}+%`]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('plans: reading', () => {
  test('need an admin token', async () => {
    assert.equal((await call('GET', '/plans', undefined, null)).status, 401);
  });

  test('lists the built-in plans in order with limits, prices and subscriber counts', async () => {
    const { status, data } = await call('GET', '/plans');
    assert.equal(status, 200);
    const ids = data.plans.map((p) => p.id);
    assert.deepEqual(ids.slice(0, 3), ['free', 'pro', 'max']);
    const pro = data.plans.find((p) => p.id === 'pro');
    assert.equal(pro.builtIn, true);
    assert.equal(pro.priceUsdMonthly, DEFAULT_CATALOG.plans.pro.priceUsdMonthly);
    assert.equal(pro.limits.aiQuizzesPerMonth, DEFAULT_CATALOG.plans.pro.limits.aiQuizzesPerMonth);
    assert.equal(typeof pro.subscribers.total, 'number');
    assert.equal(pro.canDelete, false);
    assert.match(pro.deleteBlockedReason, /free trial grants/);
    assert.deepEqual(pro.features, []);
    assert.equal(data.plans.find((p) => p.id === 'free').canDelete, false);
    assert.equal(data.trial.plan, 'pro');
    assert.ok(data.limitRules.maxPdfMb);
  });

  test('one plan in full, and 404 for an unknown one', async () => {
    const { status, data } = await call('GET', '/plans/max');
    assert.equal(status, 200);
    assert.equal(data.id, 'max');
    assert.equal(data.defaults.priceUsdMonthly, DEFAULT_CATALOG.plans.max.priceUsdMonthly);
    assert.ok(Array.isArray(data.recentSubscribers));
    assert.ok(Array.isArray(data.history));
    assert.equal((await call('GET', '/plans/nosuchplan')).status, 404);
    assert.equal((await call('GET', '/plans/Bad_Id!')).status, 404);
  });
});

describe('plans: create, edit, archive, delete', () => {
  test('rejects bad input without changing anything', async () => {
    const bad = async (body, code = 400) => assert.equal((await call('POST', '/plans', body)).status, code, JSON.stringify(body));
    await bad({ id: 'free', name: 'Free again' });
    await bad({ id: 'Bad Id', name: 'Nope' });
    await bad({ id: planId });
    await bad({ id: planId, name: 'X' });
    await bad({ id: planId, name: 'Starter' }, 409); // name already taken
    await bad({ id: 'pro', name: 'Another' }, 409); // id already taken
    await bad({ id: planId, name: 'Gold', priceUsdYearly: 20 }); // yearly price needs a yearly product
    await bad({ id: planId, name: 'Gold', productId: `${planId}.m`, priceUsdMonthly: 0 });
    await bad({ id: planId, name: 'Gold', limits: { maxPdfMb: 9999 } });
    await bad({ id: planId, name: 'Gold', limits: { adFree: 'yes' } });
    assert.equal((await call('GET', `/plans/${planId}`)).status, 404);
  });

  test('creates a plan, shows it in the list, and starts from the Starter limits', async () => {
    const created = await call('POST', '/plans', {
      id: planId,
      name: `Gold ${tag.slice(-4)}`,
      description: 'Everything in Starter, plus more.',
      features: ['  Unlimited   flashcards ', '', 'Priority support'],
      priceUsdMonthly: 8,
      priceUsdYearly: 80,
      productId: `${planId}.monthly`,
      productIdYearly: `${planId}.yearly`,
      limits: { aiQuizzesPerMonth: 900 },
    });
    assert.equal(created.status, 201, JSON.stringify(created.data));
    assert.equal(created.data.builtIn, false);
    assert.equal(created.data.inApp, true);
    assert.deepEqual(created.data.features, ['Unlimited flashcards', 'Priority support']);
    assert.equal(created.data.limits.aiQuizzesPerMonth, 900);
    assert.equal(created.data.limits.maxPdfMb, DEFAULT_CATALOG.plans.pro.limits.maxPdfMb);
    assert.equal(created.data.canDelete, true);
    assert.ok(created.data.rank > PLANS.max.rank - 1);
    const list = await call('GET', '/plans');
    assert.ok(list.data.plans.some((p) => p.id === planId));
    const offered = publicCatalog().plans[planId];
    assert.ok(offered && offered.active, 'offered to clients');
    assert.deepEqual(offered.features, ['Unlimited flashcards', 'Priority support']);
    assert.equal(publicCatalog().trialPlan, 'pro');
    assert.equal(created.data.history[0].action, 'plan.create');
  });

  test('edits limits, price and text, and records what changed', async () => {
    const r = await call('PUT', `/plans/${planId}`, { description: 'Updated', priceUsdMonthly: 9, limits: { maxPdfMb: 40, adFree: false } });
    assert.equal(r.status, 200, JSON.stringify(r.data));
    assert.equal(r.data.priceUsdMonthly, 9);
    assert.equal(r.data.limits.maxPdfMb, 40);
    assert.equal(r.data.limits.adFree, false);
    assert.equal(PLANS[planId].limits.maxPdfMb, 40, 'live immediately');
    const audit = await pool.query("SELECT details FROM admin_audit_log WHERE action = 'plan.update' AND target_id = $1 AND admin_email = $2", [planId, adminEmail]);
    assert.ok(audit.rows[0].details.changed.includes('limits.maxPdfMb'));
    assert.ok(audit.rows[0].details.changed.includes('priceUsdMonthly'));
    assert.equal((await call('PUT', `/plans/${planId}`, { priceUsdMonthly: -1 })).status, 400);
    assert.equal((await call('PUT', `/plans/${planId}`, { limits: { maxFilesPerQuiz: 0 } })).status, 400);
  });

  test('features are cleaned and validated', async () => {
    const bad = async (features) => assert.equal((await call('PUT', `/plans/${planId}`, { features })).status, 400, JSON.stringify(features));
    await bad('nope');
    await bad([1, 2]);
    await bad(Array.from({ length: 9 }, (_, i) => `Feature ${i}`));
    await bad(['x'.repeat(81)]);
    const r = await call('PUT', `/plans/${planId}`, { features: ['One', 'Two'] });
    assert.equal(r.status, 200);
    assert.deepEqual(PLANS[planId].features, ['One', 'Two']);
    assert.deepEqual(publicCatalog().plans[planId].features, ['One', 'Two']);
    assert.equal((await call('PUT', `/plans/${planId}`, { features: [] })).data.features.length, 0);
  });

  test('Starter and Pro are fully editable; only Free is protected', async () => {
    const proBefore = PLANS.pro.description;
    const ok = await call('PUT', '/plans/pro', { description: 'Tested description', features: ['Tested feature'] });
    assert.equal(ok.status, 200);
    assert.equal(ok.data.description, 'Tested description');
    assert.deepEqual(ok.data.features, ['Tested feature']);
    assert.equal(ok.data.modified, true);
    const reset = await call('POST', '/plans/pro/reset');
    assert.equal(reset.status, 200);
    assert.equal(reset.data.description, proBefore);
    assert.deepEqual(reset.data.features, []);

    // rename + disable Pro (id max), and the app catalogue follows
    const renamed = await call('PUT', '/plans/max', { name: 'Pro Plus', active: false });
    assert.equal(renamed.status, 200, JSON.stringify(renamed.data));
    assert.equal(publicCatalog().plans.max.name, 'Pro Plus');
    assert.equal(publicCatalog().plans.max.active, false);
    assert.equal((await call('PUT', '/plans/max', { name: 'Starter' })).status, 409, 'names stay unique');
    assert.equal((await call('POST', '/plans/max/reset')).status, 200);
    assert.equal(PLANS.max.name, 'Pro');
    assert.equal(PLANS.max.active, true);

    assert.equal((await call('PUT', '/plans/free', { priceUsdMonthly: 3 })).status, 409);
    assert.equal((await call('PUT', '/plans/free', { name: 'Starter' })).status, 409);
    assert.equal((await call('PUT', '/plans/free', { active: false })).status, 409);
    assert.equal((await call('PUT', '/plans/free', { rank: 9 })).status, 409);
    assert.equal((await call('DELETE', '/plans/free')).status, 409);
    assert.equal((await call('DELETE', '/plans/pro')).status, 409, 'the trial plan stays');
    assert.equal((await call('POST', `/plans/${planId}/reset`)).status, 409);
  });

  test('a built-in plan can be deleted when unused, and restored from its defaults', async (t) => {
    const max = (await call('GET', '/plans')).data.plans.find((p) => p.id === 'max');
    if (!max.canDelete) {
      // the development database has real people on Pro: deleting must be refused, nothing changes
      assert.equal((await call('DELETE', '/plans/max')).status, 409);
      assert.ok(PLANS.max);
      return t.skip('Pro has subscribers in this database');
    }
    const del = await call('DELETE', '/plans/max');
    assert.equal(del.status, 200, JSON.stringify(del.data));
    assert.equal(publicCatalog().plans.max, undefined, 'gone from the app catalogue');
    assert.ok(!(await call('GET', '/plans')).data.plans.some((p) => p.id === 'max'));
    const back = await call('POST', '/plans/max/reset');
    assert.equal(back.status, 200, JSON.stringify(back.data));
    assert.equal(publicCatalog().plans.max.name, 'Pro');
    assert.equal(publicCatalog().plans.max.priceUsdMonthly, DEFAULT_CATALOG.plans.max.priceUsdMonthly);
  });

  test('a plan someone is on cannot be deleted; archiving stops new use but keeps them', async () => {
    const email = `${tag}+member@studybuddy.test`;
    userEmails.push(email);
    const reg = await fetch(`${base}/api/auth/register`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ email, password, name: 'Plan member', role: 'student' }) });
    const regData = await reg.json();
    const ver = await fetch(`${base}/api/auth/verify-email`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ email, code: regData.devCode }) });
    const userId = (await ver.json()).user.id;

    const set = await call('POST', `/users/${userId}/subscription/set`, { plan: planId, days: 30 });
    assert.equal(set.status, 200, JSON.stringify(set.data));
    const detail = await call('GET', `/plans/${planId}`);
    assert.equal(detail.data.subscribers.total, 1);
    assert.equal(detail.data.subscribers.admin, 1);
    assert.equal(detail.data.recentSubscribers[0].email, email);
    assert.equal(detail.data.canDelete, false);

    const blocked = await call('DELETE', `/plans/${planId}`);
    assert.equal(blocked.status, 409);
    assert.match(blocked.data.error.message, /1 person is on/);

    const archived = await call('PUT', `/plans/${planId}`, { active: false });
    assert.equal(archived.status, 200);
    assert.equal(archived.data.active, false);
    assert.equal(publicCatalog().plans[planId].active, false, 'listed for its members but no longer on sale');
    assert.equal((await call('POST', `/users/${userId}/subscription/set`, { plan: planId, days: 5 })).status, 400, 'cannot be given out');
    assert.equal((await call('GET', `/plans/${planId}`)).data.subscribers.total, 1, 'existing member keeps it');

    assert.equal((await call('POST', `/users/${userId}/subscription/set`, { plan: 'free' })).status, 200);
    assert.equal((await call('GET', `/plans/${planId}`)).data.canDelete, true);
  });

  test('the trial plan is protected, and trial settings are validated', async () => {
    // Free as the trial plan switches the trial off: nobody can start one, and Free gets no trial badge.
    const off = await call('PUT', '/trial-settings', { plan: 'free' });
    assert.equal(off.status, 200, JSON.stringify(off.data));
    assert.equal(off.data.trial.plan, 'free');
    assert.equal(trialOffered(), false);
    assert.ok(!off.data.plans.some((p) => p.isTrialPlan), 'no plan is marked as the trial plan');
    assert.equal((await call('PUT', '/trial-settings', { plan: 'pro' })).status, 200);
    assert.equal(trialOffered(), true);
    assert.equal((await call('PUT', '/trial-settings', { plan: 'nope' })).status, 400);
    assert.equal((await call('PUT', '/trial-settings', { days: 0 })).status, 400);
    assert.equal((await call('PUT', '/trial-settings', { plan: planId })).status, 400, 'archived plans cannot be the trial');
    assert.equal((await call('PUT', `/plans/${planId}`, { active: true })).status, 200);

    const set = await call('PUT', '/trial-settings', { plan: planId, days: 14 });
    assert.equal(set.status, 200, JSON.stringify(set.data));
    assert.deepEqual(set.data.trial, { days: 14, plan: planId });
    assert.equal((await call('DELETE', `/plans/${planId}`)).status, 409);
    assert.equal((await call('PUT', `/plans/${planId}`, { active: false })).status, 409);

    const back = await call('PUT', '/trial-settings', { plan: 'pro', days: 7 });
    assert.equal(back.status, 200);
    assert.deepEqual(back.data.trial, { days: 7, plan: 'pro' });

    // A form opened on an older setting is refused instead of writing that old setting back.
    const stale = await call('PUT', '/trial-settings', { plan: 'free', days: 7, expect: { days: 3, plan: 'pro' } });
    assert.equal(stale.status, 409);
    assert.equal(stale.data.error.code, 'stale');
    assert.equal(trialOffered(), true, 'the refused save changed nothing');
    const fresh = await call('PUT', '/trial-settings', { plan: 'pro', days: 5, expect: { days: 7, plan: 'pro' } });
    assert.equal(fresh.status, 200);
    assert.deepEqual(fresh.data.trial, { days: 5, plan: 'pro' });
    assert.equal((await call('PUT', '/trial-settings', { days: 7 })).status, 200);
  });

  test('product ids stay unique, and cannot change under paying subscribers', async () => {
    assert.equal((await call('PUT', `/plans/${planId}`, { productId: PLANS.pro.productId })).status, 409);
    await pool.query("UPDATE subscriptions SET product_id = $1, status = 'active', access_until = now() + interval '5 days' WHERE user_id = (SELECT id FROM users WHERE email = $2)", [`${planId}.monthly`, `${tag}+member@studybuddy.test`]);
    const r = await call('PUT', `/plans/${planId}`, { productId: `${planId}.other`, priceUsdMonthly: 9 });
    assert.equal(r.status, 409);
    assert.equal(r.data.error.code, 'product_in_use');
    await pool.query("UPDATE subscriptions SET product_id = NULL, status = 'none', access_until = NULL WHERE user_id = (SELECT id FROM users WHERE email = $1)", [`${tag}+member@studybuddy.test`]);
  });

  test('deletes a plan nobody uses, and it disappears everywhere', async () => {
    const del = await call('DELETE', `/plans/${planId}`);
    assert.equal(del.status, 200, JSON.stringify(del.data));
    assert.equal((await call('GET', `/plans/${planId}`)).status, 404);
    assert.ok(!(await call('GET', '/plans')).data.plans.some((p) => p.id === planId));
    assert.equal(PLANS[planId], undefined);
    assert.equal((await call('DELETE', `/plans/${planId}`)).status, 404);
    const audit = await pool.query("SELECT action FROM admin_audit_log WHERE target_id = $1 AND admin_email = $2 ORDER BY id", [planId, adminEmail]);
    assert.deepEqual(audit.rows.map((r) => r.action).filter((a) => a !== 'plan.update'), ['plan.create', 'plan.delete']);
  });
});

describe('plans: admin changes reach the app', () => {
  test('a user sees a new plan, its edits, disabling and deletion through /api/subscription', async () => {
    const id = `w${Date.now().toString(36)}`.slice(0, 12);
    const email = `${tag}+viewer@studybuddy.test`;
    userEmails.push(email);
    const json = { 'content-type': 'application/json' };
    const reg = await (await fetch(`${base}/api/auth/register`, { method: 'POST', headers: json, body: JSON.stringify({ email, password, name: 'App viewer', role: 'student' }) })).json();
    const ver = await (await fetch(`${base}/api/auth/verify-email`, { method: 'POST', headers: json, body: JSON.stringify({ email, code: reg.devCode }) })).json();
    const catalog = async () => {
      // the request itself refreshes the catalogue (ensurePlans); the admin change is already live in-process
      const res = await fetch(`${base}/api/subscription`, { headers: { authorization: `Bearer ${ver.accessToken}` } });
      assert.equal(res.status, 200);
      return (await res.json()).catalog;
    };

    assert.equal((await catalog()).plans[id], undefined);
    const created = await call('POST', '/plans', { id, name: `Scholar ${tag.slice(-3)}`, description: 'For exam season', features: ['Past papers'], priceUsdMonthly: 4, productId: `${id}.m` });
    assert.equal(created.status, 201, JSON.stringify(created.data));
    let c = await catalog();
    assert.equal(c.plans[id].name, `Scholar ${tag.slice(-3)}`);
    assert.deepEqual(c.plans[id].features, ['Past papers']);
    assert.equal(c.plans[id].active, true);
    assert.equal(c.plans[id].priceUsdMonthly, 4);
    assert.equal(c.trialPlan, 'pro');
    assert.ok(c.plans.free && c.plans.pro, 'the whole catalogue travels with every response');
    const ranks = Object.values(c.plans).map((p) => p.rank);
    assert.deepEqual(ranks, [...ranks].sort((a, b) => a - b), 'in rank order');

    await call('PUT', `/plans/${id}`, { name: `Scholar Plus ${tag.slice(-3)}`, priceUsdMonthly: 5, features: ['Past papers', 'Study groups'] });
    c = await catalog();
    assert.equal(c.plans[id].name, `Scholar Plus ${tag.slice(-3)}`);
    assert.equal(c.plans[id].priceUsdMonthly, 5);
    assert.equal(c.plans[id].features.length, 2);

    await call('PUT', `/plans/${id}`, { active: false });
    assert.equal((await catalog()).plans[id].active, false);

    const trial = await call('PUT', '/trial-settings', { days: 10, plan: 'pro' });
    assert.equal(trial.status, 200);
    c = await catalog();
    assert.equal(c.trialDays, 10);
    await call('PUT', '/trial-settings', { days: 7, plan: 'pro' });

    assert.equal((await call('DELETE', `/plans/${id}`)).status, 200);
    assert.equal((await catalog()).plans[id], undefined);
  });
});
