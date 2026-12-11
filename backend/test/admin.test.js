// Admin panel API: separate sign-in, user moderation, plan grants, AI controls,
// announcements and the audit trail. Uses throwaway accounts (tagged below) and removes them.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { resetLimits } from '../src/lib/ratelimit.js';
import { config } from '../src/lib/config.js';
import { expirePlans, loadPlans } from '../src/lib/plans.js';
import { pool } from '../src/lib/db.js';
import { clearSettingsCache } from '../src/lib/settings.js';
import { hashPassword } from '../src/lib/security.js';
import { trialKey } from '../src/lib/subscriptions.js';

const tag = `adm${Date.now()}`;
const password = 'correct horse battery';
const realAi = { ...config.ai };
let base;
let server;
let admin; // { token, email }
const userEmails = [];
let savedPlans; // the stored plan catalogue, if any: these tests assume the built-in one

async function call(method, path, body, token) {
  const res = await fetch(base + path, {
    method,
    headers: {
      'content-type': 'application/json',
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({}));
  return { status: res.status, data };
}

const api = (method, path, body) => call(method, `/api/admin${path}`, body, admin.token);

async function makeAdmin(label) {
  const email = `${tag}+${label}@studybuddy.test`;
  await pool.query('INSERT INTO admins (email, password_hash, name) VALUES ($1, $2, $3)', [
    email,
    await hashPassword(password),
    `Admin ${label}`,
  ]);
  return email;
}

async function adminLogin(email, pw = password) {
  return call('POST', '/api/admin/auth/login', { email, password: pw });
}

async function signUp(label, role = 'student') {
  const email = `${tag}+${label}@studybuddy.test`;
  userEmails.push(email);
  const reg = await call('POST', '/api/auth/register', { email, password, name: `User ${label}`, role });
  assert.equal(reg.status, 201);
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  assert.equal(ver.status, 200);
  return { email, id: ver.data.user.id, token: ver.data.accessToken };
}

before(async () => {
  await resetLimits('admin-login:'); // DB-backed limiter: earlier runs would otherwise count against this one
  // Unlike the Express app (which only read the stored catalogue at start-up), every request here refreshes it,
  // so a catalogue edited in a real panel would change the limits asserted below. Set it aside for the run.
  savedPlans = (await pool.query("SELECT value, updated_at, updated_by FROM app_settings WHERE key = 'plans'")).rows[0] ?? null;
  await pool.query("DELETE FROM app_settings WHERE key = 'plans'");
  expirePlans();
  await loadPlans();
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
  const email = await makeAdmin('main');
  const login = await adminLogin(email);
  assert.equal(login.status, 200);
  admin = { email, token: login.data.token };
});

after(async () => {
  Object.assign(config.ai, realAi);
  if (savedPlans) {
    await pool.query(
      "INSERT INTO app_settings (key, value, updated_at, updated_by) VALUES ('plans', $1, $2, $3) ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at, updated_by = EXCLUDED.updated_by",
      [savedPlans.value, savedPlans.updated_at, savedPlans.updated_by],
    );
  } else {
    await pool.query("DELETE FROM app_settings WHERE key = 'plans'");
  }
  for (const email of userEmails) {
    await pool.query('DELETE FROM trial_claims WHERE email_hash = $1', [trialKey(email)]);
  }
  await pool.query('DELETE FROM users WHERE email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admin_audit_log WHERE admin_email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admin_announcements WHERE admin_email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admins WHERE email LIKE $1', [`${tag}+%`]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('admin sign-in', () => {
  test('every admin route needs an admin token', async () => {
    for (const path of ['/stats', '/users', '/subscriptions', '/ai/overview', '/announcements', '/audit']) {
      const res = await call('GET', `/api/admin${path}`);
      assert.equal(res.status, 401, path);
      assert.equal(res.data.error.code, 'admin_session_expired');
    }
  });

  test('app tokens are refused by the admin API, and admin tokens by the app API', async () => {
    const student = await signUp('tokens');
    assert.equal((await call('GET', '/api/admin/stats', undefined, student.token)).status, 401);
    assert.equal((await call('GET', '/api/me', undefined, admin.token)).status, 401);
  });

  test('wrong password and unknown email give the same answer', async () => {
    const wrong = await adminLogin(admin.email, 'not the password');
    const unknown = await adminLogin(`${tag}+nobody@studybuddy.test`);
    assert.equal(wrong.status, 401);
    assert.equal(unknown.status, 401);
    assert.deepEqual(wrong.data, unknown.data);
  });

  test('five wrong passwords lock the account', async () => {
    const email = await makeAdmin('lock');
    for (let i = 0; i < 5; i++) assert.equal((await adminLogin(email, 'wrong password')).status, 401);
    const locked = await adminLogin(email);
    assert.equal(locked.status, 429);
    assert.equal(locked.data.error.code, 'account_locked');
  });

  test('disabled admins cannot sign in and live tokens stop working', async () => {
    const email = await makeAdmin('disabled');
    const { data } = await adminLogin(email);
    assert.equal((await call('GET', '/api/admin/stats', undefined, data.token)).status, 200);
    await pool.query('UPDATE admins SET disabled = true WHERE email = $1', [email]);
    assert.equal((await call('GET', '/api/admin/stats', undefined, data.token)).status, 401);
    assert.equal((await adminLogin(email)).status, 401);
  });

  test('logout ends the session everywhere; changing the password returns a fresh token', async () => {
    const email = await makeAdmin('session');
    const first = (await adminLogin(email)).data.token;
    const second = (await adminLogin(email)).data.token;
    assert.equal((await call('POST', '/api/admin/auth/logout', {}, first)).status, 200);
    assert.equal((await call('GET', '/api/admin/auth/me', undefined, second)).status, 401);

    const again = (await adminLogin(email)).data.token;
    const bad = await call('POST', '/api/admin/auth/password', { currentPassword: 'nope nope', newPassword: 'another long one' }, again);
    assert.equal(bad.status, 401);
    const ok = await call('POST', '/api/admin/auth/password', { currentPassword: password, newPassword: 'another long one' }, again);
    assert.equal(ok.status, 200);
    assert.equal((await call('GET', '/api/admin/auth/me', undefined, again)).status, 401);
    assert.equal((await call('GET', '/api/admin/auth/me', undefined, ok.data.token)).status, 200);
    assert.equal((await adminLogin(email, 'another long one')).status, 200);
  });
});

describe('dashboard and user list', () => {
  let alice;
  let teacher;
  before(async () => {
    alice = await signUp('alice');
    teacher = await signUp('teach', 'teacher');
  });

  test('stats reports totals, 30 zero-filled days and the plan split', async () => {
    const { status, data } = await api('GET', '/stats');
    assert.equal(status, 200);
    assert.ok(data.users.total >= 2);
    assert.ok(data.users.students >= 1 && data.users.teachers >= 1);
    assert.ok(data.users.newToday >= 2);
    assert.equal(data.signupsByDay.length, 30);
    assert.equal(data.aiByDay.length, 30);
    assert.ok(data.signupsByDay.at(-1).count >= 2);
    assert.equal(data.plans.free + data.plans.trial + data.plans.pro + data.plans.max, data.users.total);
    // Summaries of the newer pages, shown on the Overview.
    for (const k of ['newPaid', 'cancelled', 'refunds', 'cancelling', 'trialsRunning', 'trialsFinished']) assert.equal(typeof data.revenue[k], 'number', k);
    for (const k of ['total', 'new', 'openBugs', 'resolved']) assert.equal(typeof data.feedback[k], 'number', k);
    assert.ok(Array.isArray(data.feedback.latest) && data.feedback.latest.length <= 3);
    assert.equal(typeof data.announcements.scheduled, 'number');
    assert.ok(data.system.admins.active >= 1);
    assert.ok(data.system.admins.twoFactor <= data.system.admins.active);
    assert.ok(Array.isArray(data.system.failedJobs));
    assert.equal(typeof data.system.cron, 'boolean');
  });

  test('stats shows the newest unanswered feedback and the next scheduled announcement', async () => {
    const sent = await call('POST', '/api/feedback', { category: 'bug', message: `${tag} the timer froze on question 3` }, alice.token);
    assert.equal(sent.status, 201, JSON.stringify(sent.data));
    const at = new Date(Date.now() + 2 * 3600_000).toISOString();
    const scheduled = await api('POST', '/announcements', { title: `${tag} exam week`, body: 'Mock tests are open all week.', audience: 'all', scheduledAt: at });
    assert.equal(scheduled.status, 201, JSON.stringify(scheduled.data));
    try {
      const { data } = await api('GET', '/stats');
      const mine = data.feedback.latest.find((m) => m.message.includes(tag));
      assert.ok(mine, 'new feedback is listed');
      assert.equal(mine.category, 'bug');
      assert.equal(mine.status, 'new');
      assert.ok(data.feedback.new >= 1 && data.feedback.openBugs >= 1);
      assert.ok(data.announcements.scheduled >= 1);
      assert.ok(data.announcements.next.at <= at);
    } finally {
      await api('DELETE', `/announcements/${scheduled.data.id}`);
    }
  });

  test('search, role and plan filters', async () => {
    const byEmail = await api('GET', `/users?q=${encodeURIComponent(`${tag}+alice`)}`);
    assert.equal(byEmail.data.total, 1);
    assert.equal(byEmail.data.items[0].email, alice.email);
    assert.equal(byEmail.data.items[0].plan, 'free');

    const byId = await api('GET', `/users?q=${alice.id}`);
    assert.equal(byId.data.items[0]?.id, alice.id);

    const teachers = await api('GET', `/users?q=${encodeURIComponent(tag)}&role=teacher`);
    assert.deepEqual(teachers.data.items.map((u) => u.email), [teacher.email]);

    const wildcard = await api('GET', `/users?q=${encodeURIComponent('%')}`);
    assert.equal(wildcard.status, 200);
    assert.ok(wildcard.data.total < (await api('GET', '/users')).data.total, '% is matched literally');

    const paged = await api('GET', `/users?q=${encodeURIComponent(tag)}&pageSize=1&page=2`);
    assert.equal(paged.data.items.length, 1);
    assert.ok(paged.data.pages >= 2);
  });

  test('sign-in, joined and last-active filters', async () => {
    const q = encodeURIComponent(tag);
    const total = (await api('GET', `/users?q=${q}`)).data.total;
    assert.ok(total >= 2);

    const password = await api('GET', `/users?q=${q}&signin=password`);
    assert.ok(password.data.items.some((u) => u.id === alice.id));
    assert.equal((await api('GET', `/users?q=${q}&signin=google`)).data.total, 0);

    assert.equal((await api('GET', `/users?q=${q}&joined=7d`)).data.total, total); // all created just now

    const seen = (await api('GET', `/users?q=${q}&active=30d`)).data.total;
    const never = (await api('GET', `/users?q=${q}&active=never`)).data.total;
    assert.equal(seen + never, total);

    // unknown values are ignored, never an error
    const junk = await api('GET', `/users?q=${q}&signin=x&joined=y&active=z`);
    assert.equal(junk.status, 200);
    assert.equal(junk.data.total, total);
  });

  test('user detail', async () => {
    const { status, data } = await api('GET', `/users/${alice.id}`);
    assert.equal(status, 200);
    assert.equal(data.user.email, alice.email);
    assert.equal(data.user.suspended, false);
    assert.equal(data.sessions.length, 1);
    assert.equal(data.subscription.plan, 'free');
    assert.equal(data.ai.quizLimit, 3);
    assert.equal((await api('GET', '/users/not-a-uuid')).status, 404);
    assert.equal((await api('GET', '/users/00000000-0000-4000-8000-000000000000')).status, 404);
  });
});

describe('suspending and deleting', () => {
  test('suspend signs the user out, blocks sign-in, and can be undone', async () => {
    const u = await signUp('susp');
    assert.equal((await call('GET', '/api/me', undefined, u.token)).status, 200);

    const res = await api('POST', `/users/${u.id}/suspend`, { reason: 'spam' });
    assert.equal(res.status, 200);
    assert.equal((await api('POST', `/users/${u.id}/suspend`, {})).status, 409);

    const me = await call('GET', '/api/me', undefined, u.token);
    assert.equal(me.status, 401);
    const login = await call('POST', '/api/auth/login', { email: u.email, password });
    assert.equal(login.status, 403);
    assert.equal(login.data.error.code, 'account_suspended');
    // wrong password still looks like any other failed sign-in
    assert.equal((await call('POST', '/api/auth/login', { email: u.email, password: 'wrong wrong' })).status, 401);

    const detail = await api('GET', `/users/${u.id}`);
    assert.equal(detail.data.user.suspended, true);
    assert.equal(detail.data.user.suspendedReason, 'spam');
    const suspendedList = await api('GET', `/users?q=${encodeURIComponent(u.email)}&status=suspended`);
    assert.equal(suspendedList.data.total, 1);

    assert.equal((await api('POST', `/users/${u.id}/unsuspend`)).status, 200);
    assert.equal((await api('POST', `/users/${u.id}/unsuspend`)).status, 409);
    assert.equal((await call('POST', '/api/auth/login', { email: u.email, password })).status, 200);
  });

  test('revoke sessions and unlock', async () => {
    const u = await signUp('revoke');
    assert.equal((await api('POST', `/users/${u.id}/revoke-sessions`)).status, 200);
    assert.equal((await call('GET', '/api/me', undefined, u.token)).status, 401);

    for (let i = 0; i < 8; i++) await call('POST', '/api/auth/login', { email: u.email, password: 'wrong wrong' });
    assert.equal((await call('POST', '/api/auth/login', { email: u.email, password })).status, 429);
    assert.equal((await api('POST', `/users/${u.id}/unlock`)).status, 200);
    assert.equal((await call('POST', '/api/auth/login', { email: u.email, password })).status, 200);
  });

  test('delete needs the exact email and removes the account', async () => {
    const u = await signUp('gone');
    assert.equal((await api('DELETE', `/users/${u.id}`, { confirmEmail: 'someone@else.test' })).status, 400);
    const gone = await api('DELETE', `/users/${u.id}`, { confirmEmail: ` ${u.email.toUpperCase()} ` });
    assert.equal(gone.status, 200);
    assert.equal(gone.data.appStoreRenews, false);
    assert.equal((await api('GET', `/users/${u.id}`)).status, 404);
    assert.equal((await call('GET', '/api/me', undefined, u.token)).status, 401);
    // the audit trail keeps the email even though the account is gone
    const log = await api('GET', `/audit?action=user.delete&q=${encodeURIComponent(u.email)}`);
    assert.equal(log.data.items[0].targetLabel, u.email);
  });

  test('deleting an App Store subscriber says the subscription still renews', async () => {
    const u = await signUp('apple-gone');
    await pool.query(
      `INSERT INTO subscriptions (user_id, plan, status, provider, original_transaction_id, auto_renew, access_until)
       VALUES ($1, 'pro', 'active', 'apple', $2, true, now() + interval '20 days')
       ON CONFLICT (user_id) DO UPDATE SET plan = 'pro', status = 'active', provider = 'apple',
         original_transaction_id = EXCLUDED.original_transaction_id, auto_renew = true, access_until = EXCLUDED.access_until`,
      [u.id, `test-${u.id}`],
    );
    const res = await api('DELETE', `/users/${u.id}`, { confirmEmail: u.email });
    assert.equal(res.status, 200);
    assert.equal(res.data.appStoreRenews, true);
    const log = await api('GET', `/audit?action=user.delete&q=${encodeURIComponent(u.email)}`);
    assert.equal(log.data.items[0].details.appStoreRenews, true);
  });
});

describe('plans and trials', () => {
  test('grant gives access, matches the list, extends, and revokes', async () => {
    const u = await signUp('grant');
    const bad = await api('POST', `/users/${u.id}/subscription/grant`, { plan: 'gold', days: 5 });
    assert.equal(bad.status, 400);
    assert.equal((await api('POST', `/users/${u.id}/subscription/grant`, { plan: 'pro', days: 0 })).status, 400);
    assert.equal((await api('POST', `/users/${u.id}/subscription/grant`, { plan: 'pro', days: 400 })).status, 400);

    assert.equal((await api('POST', `/users/${u.id}/subscription/grant`, { plan: 'max', days: 30, note: 'beta tester' })).status, 200);
    const sub = await call('GET', '/api/subscription', undefined, u.token);
    assert.equal(sub.data.plan, 'max');
    assert.equal(sub.data.status, 'cancelled'); // no auto-renew: runs to its end date
    const list = await api('GET', `/users?q=${encodeURIComponent(u.email)}`);
    assert.equal(list.data.items[0].plan, 'max'); // SQL bucket agrees with resolveEntitlement()

    const first = new Date((await api('GET', `/users/${u.id}`)).data.subscription.expiresAt);
    assert.equal((await api('POST', `/users/${u.id}/subscription/grant`, { plan: 'max', days: 10 })).status, 200);
    const second = new Date((await api('GET', `/users/${u.id}`)).data.subscription.expiresAt);
    assert.equal(Math.round((second - first) / 86_400_000), 10);

    const listed = await api('GET', '/subscriptions?state=paid&q=' + encodeURIComponent(u.email));
    assert.equal(listed.data.items[0].source, 'admin');
    // source / renewal / ends filters: an admin grant is never auto-renewed and here runs ~40 days
    const q = encodeURIComponent(u.email);
    const count = async (extra) => (await api('GET', `/subscriptions?state=paid&q=${q}${extra}`)).data.total;
    assert.equal(await count('&source=admin'), 1);
    assert.equal(await count('&source=apple'), 0);
    assert.equal(await count('&renewal=ends'), 1);
    assert.equal(await count('&renewal=renews'), 0);
    assert.equal(await count('&plan=pro'), 0);
    assert.equal(await count('&plan=max'), 1);
    assert.equal(await count('&ends=30d'), 0);
    await pool.query("UPDATE subscriptions SET access_until = now() + interval '3 days' WHERE user_id = $1", [u.id]);
    assert.equal(await count('&ends=7d'), 1);
    assert.equal(await count('&ends=30d'), 1);
    assert.equal((await api('GET', `/subscriptions?state=paid&q=${q}&source=x&renewal=y&ends=z`)).data.total, 1); // unknown values are ignored

    const events = await api('GET', `/subscription-events?userId=${u.id}`);
    assert.deepEqual(events.data.items.map((e) => e.type), ['ADMIN_GRANT', 'ADMIN_GRANT']);

    assert.equal((await api('POST', `/users/${u.id}/subscription/revoke`)).status, 200);
    assert.equal((await call('GET', '/api/subscription', undefined, u.token)).data.plan, 'free');
    assert.equal((await api('POST', `/users/${u.id}/subscription/revoke`)).status, 409);
  });

  test('a live App Store subscription is never overwritten', async () => {
    const u = await signUp('apple');
    await api('GET', `/users/${u.id}`); // makes sure the subscription row exists
    await pool.query(
      `UPDATE subscriptions SET plan = 'pro', status = 'active', environment = 'Sandbox',
              original_transaction_id = $2, access_until = now() + interval '10 days' WHERE user_id = $1`,
      [u.id, `orig-${tag}`],
    );
    const res = await api('POST', `/users/${u.id}/subscription/grant`, { plan: 'max', days: 30 });
    assert.equal(res.status, 409);
    assert.equal((await api('POST', `/users/${u.id}/subscription/revoke`)).status, 409);
    assert.equal((await api('POST', `/users/${u.id}/trial/extend`, { days: 5 })).status, 409);
  });

  test('extending and resetting a trial', async () => {
    const u = await signUp('trial');
    assert.equal((await api('POST', `/users/${u.id}/trial/extend`, { days: 0 })).status, 400);
    assert.equal((await api('POST', `/users/${u.id}/trial/extend`, { days: 14 })).status, 200);
    const view = await call('GET', '/api/subscription', undefined, u.token);
    assert.equal(view.data.status, 'trial');
    assert.equal(view.data.trial.daysLeft, 14);
    assert.equal(view.data.trial.eligible, false);
    assert.equal((await api('GET', `/users?q=${encodeURIComponent(u.email)}`)).data.items[0].plan, 'trial');

    assert.equal((await api('POST', `/users/${u.id}/trial/extend`, { days: 7 })).status, 200);
    assert.equal((await call('GET', '/api/subscription', undefined, u.token)).data.trial.daysLeft, 21);

    assert.equal((await api('POST', `/users/${u.id}/trial/reset`)).status, 200);
    const after = await call('GET', '/api/subscription', undefined, u.token);
    assert.equal(after.data.plan, 'free');
    assert.equal(after.data.trial.eligible, true);
    assert.equal((await call('POST', '/api/subscription/trial', {}, u.token)).status, 201);
  });
});

describe('AI controls', () => {
  test('blocking stops the chat proxy and quiz reservations; unblocking restores them', async () => {
    const u = await signUp('ai');
    config.ai.apiKey = 'test-key';
    const reserve = () =>
      call('POST', '/api/subscription/usage/reserve', {
        questionCount: 5,
        difficulty: 2,
        files: [{ kind: 'pdf', bytes: 1024 }],
      }, u.token);

    assert.equal((await reserve()).status, 201);
    assert.equal((await api('POST', `/users/${u.id}/ai/block`, { blocked: 'yes' })).status, 400);
    assert.equal((await api('POST', `/users/${u.id}/ai/block`, { blocked: true, reason: 'abuse' })).status, 200);

    const chat = await call('POST', '/api/ai/chat', { messages: [{ role: 'user', content: 'hi' }] }, u.token);
    assert.equal(chat.status, 403);
    assert.equal(chat.data.error.code, 'ai_blocked');
    const blocked = await reserve();
    assert.equal(blocked.status, 403);
    assert.equal(blocked.data.error.code, 'ai_blocked');
    assert.equal((await api('GET', `/ai/users?filter=blocked&q=${encodeURIComponent(u.email)}`)).data.total, 1);

    assert.equal((await api('POST', `/users/${u.id}/ai/block`, { blocked: false })).status, 200);
    assert.equal((await reserve()).status, 201);
  });

  test('chat calls are counted for the panel but do not use up the quiz quota', async () => {
    const u = await signUp('aichat');
    await pool.query("INSERT INTO ai_usage_events (user_id, kind) SELECT $1, 'chat' FROM generate_series(1, 5)", [u.id]);
    const sub = await call('GET', '/api/subscription', undefined, u.token);
    assert.equal(sub.data.usage.used, 0);
    const detail = await api('GET', `/users/${u.id}`);
    assert.equal(detail.data.ai.chatCalls, 5);
    assert.equal(detail.data.ai.quizUsed, 0);
    const row = (await api('GET', `/ai/users?q=${encodeURIComponent(u.email)}`)).data.items[0];
    assert.equal(row.chat, 5);
    assert.equal(row.quizLimit, 3);
  });

  test('reset quota gives the month back', async () => {
    const u = await signUp('quota');
    const reserve = () =>
      call('POST', '/api/subscription/usage/reserve', {
        questionCount: 5,
        difficulty: 2,
        files: [{ kind: 'pdf', bytes: 1024 }],
      }, u.token);
    for (let i = 0; i < 3; i++) assert.equal((await reserve()).status, 201);
    const full = await reserve();
    assert.equal(full.status, 402);
    assert.equal(full.data.error.code, 'quota_exceeded');

    const reset = await api('POST', `/users/${u.id}/ai/reset-quota`);
    assert.equal(reset.status, 200);
    assert.equal(reset.data.released, 3);
    assert.equal((await reserve()).status, 201);
  });

  test('overview', async () => {
    const { status, data } = await api('GET', '/ai/overview');
    assert.equal(status, 200);
    assert.equal(data.byDay.length, 30);
    assert.equal(typeof data.configured, 'boolean');
    assert.ok(data.month.quiz >= 3);
    assert.ok(Array.isArray(data.topUsers));
  });
});

describe('announcements and audit', () => {
  test('preview, send to one user, and it shows up in their notifications', async () => {
    const u = await signUp('notify');
    assert.equal((await api('POST', '/announcements/preview', { audience: 'nobody' })).status, 400);
    assert.equal((await api('POST', '/announcements/preview', { audience: 'user', userId: u.id })).data.recipients, 1);
    assert.ok((await api('POST', '/announcements/preview', { audience: 'all' })).data.recipients >= 1);

    assert.equal((await api('POST', '/announcements', { title: '', audience: 'all' })).status, 400);
    const sent = await api('POST', '/announcements', {
      title: 'Exam week tips',
      body: 'New practice sets are live.',
      audience: 'user',
      userId: u.id,
    });
    assert.equal(sent.status, 201);
    assert.equal(sent.data.recipients, 1);

    const inbox = await call('GET', '/api/notifications', undefined, u.token);
    const note = inbox.data.items.find((n) => n.title === 'Exam week tips');
    assert.ok(note, 'recipient sees it');
    assert.equal(note.read, false);

    const history = await api('GET', '/announcements');
    assert.equal(history.data.items[0].title, 'Exam week tips');
    assert.equal(history.data.items[0].recipients, 1);
  });

  test('suspended and unverified accounts are skipped', async () => {
    const u = await signUp('skipped');
    await api('POST', `/users/${u.id}/suspend`, {});
    const sent = await api('POST', '/announcements', { title: 'Hi', audience: 'user', userId: u.id });
    assert.equal(sent.data.recipients, 0);
    assert.equal((await api('POST', '/announcements', { title: 'Hi', audience: 'user', userId: '00000000-0000-4000-8000-000000000000' })).status, 404);
  });

  test('every action above left an audit entry with who, what and on whom', async () => {
    const log = await api('GET', `/audit?q=${encodeURIComponent(tag)}&pageSize=100`);
    assert.equal(log.status, 200);
    const actions = new Set(log.data.items.map((e) => e.action));
    for (const a of [
      'admin.login', 'user.suspend', 'user.unsuspend', 'user.unlock', 'user.revoke_sessions', 'user.delete',
      'subscription.grant', 'subscription.revoke', 'trial.extend', 'trial.reset',
      'ai.block', 'ai.unblock', 'ai.reset_quota', 'announcement.send',
    ]) {
      assert.ok(actions.has(a), `missing ${a}`);
    }
    const grant = log.data.items.find((e) => e.action === 'subscription.grant');
    assert.equal(grant.admin, admin.email);
    assert.equal(grant.targetType, 'user');
    assert.equal(grant.details.plan, 'max');

    const grouped = await api('GET', '/audit?action=user');
    assert.ok(grouped.data.items.every((e) => e.action.startsWith('user')));
  });

  test('filters by date range and exports the filtered log as CSV, audited', async () => {
    const q = `q=${encodeURIComponent(tag)}`;
    const all = await api('GET', `/audit?${q}&pageSize=1`);
    const week = await api('GET', `/audit?${q}&range=7d&pageSize=1`);
    assert.ok(week.data.total >= 1 && week.data.total <= all.data.total, 'entries from this run fall in the last 7 days');
    const hour = await api('GET', `/audit?${q}&range=24h&pageSize=1`);
    assert.ok(hour.data.total >= 1);
    assert.equal((await api('GET', `/audit?${q}&range=bogus&pageSize=1`)).data.total, all.data.total, 'an unknown range means all time');

    // push one entry 40 days back: it must leave the 7d and 30d windows but stay in 90d and all time
    await pool.query(
      `UPDATE admin_audit_log SET created_at = now() - interval '40 days'
        WHERE id = (SELECT id FROM admin_audit_log WHERE action = 'announcement.send' AND admin_email LIKE $1 ORDER BY id LIMIT 1)`,
      [`${tag}+%`],
    );
    const count = async (range) => (await api('GET', `/audit?action=announcement&${q}&range=${range}&pageSize=1`)).data.total;
    const [d7, d30, d90, everything] = [await count('7d'), await count('30d'), await count('90d'), await count('all')];
    assert.ok(d7 < everything && d30 < everything);
    assert.equal(d90, everything);

    const weekNow = await api('GET', `/audit?${q}&range=7d&pageSize=1`);
    const res = await fetch(`${base}/api/admin/audit/export?${q}&range=7d`, { headers: { authorization: `Bearer ${admin.token}` } });
    assert.equal(res.status, 200);
    assert.match(res.headers.get('content-type'), /text\/csv/);
    assert.match(res.headers.get('content-disposition'), /studybuddy-audit-log-\d{4}-\d{2}-\d{2}\.csv/);
    const lines = (await res.text()).replace(/^﻿/, '').trim().split('\r\n');
    assert.equal(lines[0], 'when_utc,admin,action,target_type,target_id,target,ip,details');
    assert.equal(lines.length - 1, weekNow.data.total, 'one row per matching entry');
    // every row is this run's (the old assertion wanted the main admin only, but the sign-in tests' admins match `q` too)
    assert.ok(lines.slice(1).every((l) => l.includes(`"${tag}+`)));

    const log = await api('GET', `/audit?action=audit.export&${q}`);
    assert.equal(log.data.items[0].details.range, '7d');
    assert.equal((await call('GET', '/api/admin/audit/export', undefined, undefined)).status, 401);
  });
});

// ───────── Plan control, AI provider settings, usage ─────────

const realFetch = globalThis.fetch;
const PROVIDER = 'https://llm.test/v1';
const KEY = 'sk-test-abcdef1234567890';

/** Answers provider calls for PROVIDER; everything else (our own API) goes through. */
function stubProvider(handler) {
  const seen = [];
  globalThis.fetch = async (url, init) => {
    if (!String(url).startsWith(PROVIDER)) return realFetch(url, init);
    const body = JSON.parse(init.body);
    seen.push({ url: String(url), auth: init.headers.authorization, body });
    const r = handler(body, seen.length);
    return new Response(JSON.stringify(r.body), { status: r.status ?? 200, headers: { 'content-type': 'application/json' } });
  };
  return seen;
}
const unstub = () => {
  globalThis.fetch = realFetch;
};
const okReply = (usage = { prompt_tokens: 120, completion_tokens: 30 }) => ({
  body: { choices: [{ message: { role: 'assistant', content: 'Hi' } }], usage },
});

async function detail(id) {
  const r = await api('GET', `/users/${id}`);
  assert.equal(r.status, 200);
  return r.data;
}

describe('plan control', () => {
  test('sets Starter for a number of days, switches to Pro keeping the end date, then back to Free', async () => {
    const u = await signUp('plan1');
    const pro = await api('POST', `/users/${u.id}/subscription/set`, { plan: 'pro', days: 30, note: 'support' });
    assert.equal(pro.status, 200);
    let sub = (await detail(u.id)).subscription;
    assert.equal(sub.plan, 'pro');
    assert.equal(sub.adminGranted, true);
    const end = sub.expiresAt;

    const max = await api('POST', `/users/${u.id}/subscription/set`, { plan: 'max' });
    assert.equal(max.status, 200);
    sub = (await detail(u.id)).subscription;
    assert.equal(sub.plan, 'max');
    assert.equal(sub.expiresAt, end, 'no days given: end date unchanged');

    const free = await api('POST', `/users/${u.id}/subscription/set`, { plan: 'free' });
    assert.equal(free.status, 200);
    assert.equal((await detail(u.id)).subscription.plan, 'free');
  });

  test('"no end date" never expires; an upgrade needs days or no end date', async () => {
    const u = await signUp('plan2');
    const missing = await api('POST', `/users/${u.id}/subscription/set`, { plan: 'pro' });
    assert.equal(missing.status, 400);
    const forever = await api('POST', `/users/${u.id}/subscription/set`, { plan: 'max', forever: true });
    assert.equal(forever.status, 200);
    const sub = (await detail(u.id)).subscription;
    assert.equal(sub.plan, 'max');
    assert.ok(new Date(sub.expiresAt).getUTCFullYear() >= 2100);
  });

  test('Free also ends a running trial', async () => {
    const u = await signUp('plan3');
    assert.equal((await api('POST', `/users/${u.id}/trial/extend`, { days: 7 })).status, 200);
    assert.equal((await detail(u.id)).subscription.plan, 'pro');
    assert.equal((await api('POST', `/users/${u.id}/subscription/set`, { plan: 'free' })).status, 200);
    const sub = (await detail(u.id)).subscription;
    assert.equal(sub.plan, 'free');
  });

  test('rejects unknown plans and never touches a live App Store subscription', async () => {
    const u = await signUp('plan4');
    assert.equal((await api('POST', `/users/${u.id}/subscription/set`, { plan: 'platinum', days: 5 })).status, 400);
    assert.equal((await api('POST', `/users/${u.id}/subscription/set`, { plan: 'pro', days: 0 })).status, 400);
    await detail(u.id); // makes sure the subscription row exists
    await pool.query(
      `UPDATE subscriptions SET plan = 'pro', status = 'active', environment = 'Sandbox',
              access_until = now() + interval '20 days', auto_renew = true WHERE user_id = $1`,
      [u.id],
    );
    for (const body of [{ plan: 'max', days: 10 }, { plan: 'free' }]) {
      const r = await api('POST', `/users/${u.id}/subscription/set`, body);
      assert.equal(r.status, 409);
      assert.equal(r.data.error.code, 'has_subscription');
    }
    assert.equal((await detail(u.id)).subscription.plan, 'pro');
  });

  test('plan changes are audited with before and after', async () => {
    const log = await api('GET', `/audit?action=subscription.set&q=${encodeURIComponent(tag)}&pageSize=50`);
    const mine = log.data.items.find((e) => e.details?.to === 'max' && e.details?.from === 'pro');
    assert.ok(mine, 'pro to max entry');
  });
});

describe('subscriptions page', () => {
  // two sign-ups for the whole block: registration is rate limited per run
  let holder;
  let trialist;
  before(async () => {
    holder = await signUp('subs1');
    trialist = await signUp('subs2');
  });

  test('an end date can be any day up to ten years ahead, in the future only', async () => {
    const u = holder;
    const set = (body) => api('POST', `/users/${u.id}/subscription/set`, body);
    const far = new Date(Date.now() + 400 * 86_400_000);
    assert.equal((await set({ plan: 'pro', until: far.toISOString() })).status, 200);
    const sub = (await detail(u.id)).subscription;
    assert.equal(sub.plan, 'pro');
    assert.equal(new Date(sub.expiresAt).getTime(), far.getTime(), 'longer than a year is fine');

    const day = new Date(Date.now() + 40 * 86_400_000).toISOString().slice(0, 10);
    assert.equal((await set({ plan: 'max', until: day })).status, 200);
    assert.equal((await detail(u.id)).subscription.expiresAt, `${day}T23:59:59.000Z`, 'a bare date ends at the end of that day');

    for (const until of ['2001-01-01', 'next week', new Date(Date.now() + 11 * 365 * 86_400_000).toISOString()]) {
      const r = await set({ plan: 'pro', until });
      assert.equal(r.status, 400, until);
      assert.equal(r.data.error.code, 'invalid_field');
    }
    assert.equal((await detail(u.id)).subscription.plan, 'max', 'a refused date changes nothing');
    // no end date wins over a date
    assert.equal((await set({ plan: 'pro', forever: true, until: day })).status, 200);
    assert.ok(new Date((await detail(u.id)).subscription.expiresAt).getUTCFullYear() >= 2099);
  });

  test('the summary counts what the list shows', async () => {
    const u = holder;
    assert.equal((await api('POST', `/users/${u.id}/subscription/set`, { plan: 'max', days: 10 })).status, 200);
    const t = trialist;
    assert.equal((await api('POST', `/users/${t.id}/trial/extend`, { days: 3 })).status, 200);
    const { status, data } = await api('GET', '/subscriptions/summary');
    assert.equal(status, 200);
    for (const k of ['current', 'newThisWeek', 'paid', 'pro', 'max', 'trials', 'trialsEnding', 'adminGrants', 'adminForever']) {
      assert.equal(typeof data[k], 'number', k);
    }
    assert.ok(data.adminGrants >= 1 && data.max >= 1 && data.trials >= 1 && data.trialsEnding >= 1);
    assert.ok(data.paid >= data.adminGrants && data.paid >= data.pro + data.max - 0 && data.current >= data.paid + data.trials - 0);
    assert.ok(data.newThisWeek >= 2);
  });

  test('exports the filtered rows as CSV, keeps formulas inert, and is audited', async () => {
    const u = holder;
    assert.equal((await api('POST', `/users/${u.id}/subscription/set`, { plan: 'pro', forever: true })).status, 200);
    await pool.query("UPDATE users SET name = '=HYPERLINK(\"http://x\")' WHERE id = $1", [u.id]);
    const res = await fetch(`${base}/api/admin/subscriptions/export?state=paid&source=admin&q=${encodeURIComponent(u.email)}`, {
      headers: { authorization: `Bearer ${admin.token}` },
    });
    assert.equal(res.status, 200);
    assert.match(res.headers.get('content-type'), /text\/csv/);
    assert.match(res.headers.get('content-disposition'), /studybuddy-subscriptions-\d{4}-\d{2}-\d{2}\.csv/);
    const lines = (await res.text()).replace(/^\uFEFF/, '').trim().split('\r\n');
    assert.equal(lines[0], 'user_id,name,email,plan,status,source,renews,ends,no_end_date,updated');
    assert.equal(lines.length, 2, 'only the one matching row');
    assert.ok(lines[1].includes(`"${u.email}"`));
    assert.ok(lines[1].includes('"\'=HYPERLINK(""http://x"")"'), 'a leading = is defused');
    assert.ok(lines[1].includes('"Admin grant","no","","yes"'));

    const log = await api('GET', `/audit?action=subscriptions.export&q=${encodeURIComponent(tag)}`);
    assert.ok(log.data.items.length >= 1);
    assert.equal((await call('GET', '/api/admin/subscriptions/export', undefined, undefined)).status, 401);
  });
});

describe('AI provider settings', () => {
  let saved;
  let student;

  before(async () => {
    saved = (await pool.query("SELECT value, updated_by FROM app_settings WHERE key = 'ai'")).rows[0] ?? null;
    await pool.query("DELETE FROM app_settings WHERE key = 'ai'");
    clearSettingsCache();
    student = await signUp('aiset');
  });

  after(async () => {
    unstub();
    await pool.query("DELETE FROM app_settings WHERE key = 'ai'");
    if (saved) {
      await pool.query("INSERT INTO app_settings (key, value, updated_by) VALUES ('ai', $1, $2)", [JSON.stringify(saved.value), saved.updated_by]);
    }
    clearSettingsCache();
  });

  test('shows what is in use and never the key', async () => {
    const r = await api('GET', '/settings/ai');
    assert.equal(r.status, 200);
    assert.equal(typeof r.data.model, 'string');
    assert.ok(r.data.presets.length >= 4);
    assert.equal(r.data.sources.model, 'env');
    assert.ok(!('apiKey' in r.data));
    assert.ok(!JSON.stringify(r.data).includes(config.ai.apiKey || 'no-key-configured'));
  });

  test('validates every field', async () => {
    for (const bad of [
      { baseUrl: 'ftp://llm.test/v1' },
      { baseUrl: 'http://llm.test/v1' },
      { baseUrl: 'https://user:pw@llm.test/v1' },
      { baseUrl: 'not a url' },
      { model: 'has space' },
      { model: '' },
      { perMinute: 0 },
      { perMinute: 'lots' },
      { maxOutputTokens: 5 },
      { timeoutSeconds: 1000 },
      { apiKey: 'short' },
      { enabled: 'yes' },
      { maxTemperature: 1.5 },
      { maxTemperature: '' },
      { instructions: 'x'.repeat(1001) },
      { offMessage: 'y'.repeat(201) },
      { offMessage: 42 },
    ]) {
      const r = await api('PUT', '/settings/ai', bad);
      assert.equal(r.status, 400, JSON.stringify(bad));
      assert.equal(r.data.error.code, 'invalid_field');
    }
  });

  test('saves a provider; the key is encrypted at rest and never returned or audited', async () => {
    const r = await api('PUT', '/settings/ai', { baseUrl: `${PROVIDER}/`, model: 'model-x', apiKey: KEY, perMinute: 5, maxOutputTokens: 777, timeoutSeconds: 30 });
    assert.equal(r.status, 200);
    assert.equal(r.data.baseUrl, PROVIDER);
    assert.equal(r.data.model, 'model-x');
    assert.equal(r.data.keySet, true);
    assert.equal(r.data.keyHint, '••••7890');
    assert.equal(r.data.sources.apiKey, 'panel');
    assert.ok(!JSON.stringify(r.data).includes(KEY));

    const row = (await pool.query("SELECT value FROM app_settings WHERE key = 'ai'")).rows[0];
    assert.ok(!JSON.stringify(row.value).includes(KEY), 'ciphertext only');
    assert.ok(row.value.apiKeyEnc.startsWith('v1:'));

    const audit = await api('GET', '/audit?action=settings.ai.update&pageSize=5');
    assert.ok(audit.data.items.length >= 1);
    assert.ok(!JSON.stringify(audit.data).includes(KEY));
    assert.ok(audit.data.items[0].details.changed.includes('apiKey'));
  });

  test('the app now uses the saved provider, key, model and limits, and every call is recorded', async () => {
    const seen = stubProvider(() => okReply());
    const chat = await call('POST', '/api/ai/chat', { messages: [{ role: 'user', content: 'hello' }] }, student.token);
    unstub();
    assert.equal(chat.status, 200);
    assert.equal(seen.length, 1);
    assert.equal(seen[0].url, `${PROVIDER}/chat/completions`);
    assert.equal(seen[0].auth, `Bearer ${KEY}`);
    assert.equal(seen[0].body.model, 'model-x');
    assert.equal(seen[0].body.max_tokens, 777);

    await new Promise((r) => setTimeout(r, 300)); // the usage row is written after the reply
    const row = (await pool.query("SELECT * FROM ai_usage_events WHERE user_id = $1 AND kind = 'chat'", [student.id])).rows[0];
    assert.equal(row.model, 'model-x');
    assert.equal(row.prompt_tokens, 120);
    assert.equal(row.completion_tokens, 30);
    assert.ok(row.latency_ms >= 0);

    const calls = await api('GET', `/ai/calls?q=${encodeURIComponent(student.email)}`);
    assert.equal(calls.data.items[0].ok, true);
    assert.equal(calls.data.items[0].model, 'model-x');
  });

  test('failed provider calls are logged as errors, not as answers', async () => {
    stubProvider(() => ({ status: 401, body: { error: { message: `bad key ${KEY}` } } }));
    const chat = await call('POST', '/api/ai/chat', { messages: [{ role: 'user', content: 'hello' }] }, student.token);
    unstub();
    assert.equal(chat.status, 502);
    assert.ok(!JSON.stringify(chat.data).includes(KEY));
    await new Promise((r) => setTimeout(r, 300));
    const errors = await api('GET', `/ai/calls?filter=errors&q=${encodeURIComponent(student.email)}`);
    assert.equal(errors.data.items[0].ok, false);
    assert.equal(errors.data.items[0].errorCode, 'http_401');
    const d = await detail(student.id);
    assert.equal(d.ai.chatCalls, 1, 'the failure is not counted as a chat');
    assert.equal(d.ai.errors, 1);
    assert.equal(d.ai.tokens, 150);
  });

  test('"Test connection" reports success and explains failures without leaking the key', async () => {
    stubProvider(() => okReply({}));
    const good = await api('POST', '/settings/ai/test', { baseUrl: PROVIDER, model: 'model-y', apiKey: KEY });
    assert.equal(good.status, 200);
    assert.equal(good.data.ok, true);
    assert.equal(good.data.model, 'model-y');

    stubProvider(() => ({ status: 401, body: { error: { message: `Incorrect API key ${KEY}` } } }));
    const bad = await api('POST', '/settings/ai/test', {});
    unstub();
    assert.equal(bad.data.ok, false);
    assert.match(bad.data.message, /rejected the API key/);
    assert.ok(!JSON.stringify(bad.data).includes(KEY));
  });

  test('turning AI off stops the app; turning it on again restores it', async () => {
    assert.equal((await api('PUT', '/settings/ai', { enabled: false })).status, 200);
    assert.deepEqual((await call('GET', '/api/ai/status', undefined, student.token)).data, { available: false });
    const off = await call('POST', '/api/ai/chat', { messages: [{ role: 'user', content: 'hi' }] }, student.token);
    assert.equal(off.status, 503);
    await api('PUT', '/settings/ai', { enabled: true });
    assert.deepEqual((await call('GET', '/api/ai/status', undefined, student.token)).data, { available: true });
  });

  test('tutor instructions, creativity cap and the off message reach the app', async () => {
    const r = await api('PUT', '/settings/ai', { maxTemperature: 0.3, instructions: '  Answer in simple English.  ', offMessage: 'Back at 6 pm.' });
    assert.equal(r.status, 200);
    assert.equal(r.data.maxTemperature, 0.3);
    assert.equal(r.data.instructions, 'Answer in simple English.');
    assert.equal(r.data.sources.instructions, 'panel');
    const audit = await api('GET', '/audit?action=settings.ai.update&pageSize=1');
    assert.deepEqual(audit.data.items[0].details.changed.sort(), ['instructions', 'maxTemperature', 'offMessage']);

    const before = (await pool.query('SELECT now() AS t')).rows[0].t; // the DB's clock, not ours
    const seen = stubProvider(() => okReply());
    const chat = await call('POST', '/api/ai/chat', { messages: [{ role: 'system', content: 'You are a tutor.' }, { role: 'user', content: 'hi' }], temperature: 0.9 }, student.token);
    const quiz = await call('POST', '/api/ai/chat', { messages: [{ role: 'user', content: 'make a quiz' }], json: true }, student.token);
    unstub();
    // These calls must not change the per-person counts other tests assert for this student.
    await new Promise((r) => setTimeout(r, 300));
    await pool.query('DELETE FROM ai_usage_events WHERE user_id = $1 AND created_at >= $2', [student.id, before]);
    assert.equal(chat.status, 200);
    assert.equal(quiz.status, 200);
    assert.equal(seen[0].body.temperature, 0.3, 'capped');
    assert.deepEqual(seen[0].body.messages.map((m) => m.role), ['system', 'system', 'user']);
    assert.match(seen[0].body.messages[1].content, /Answer in simple English\./);
    assert.equal(seen[1].body.messages.length, 1, 'JSON requests keep their exact prompt');

    await api('PUT', '/settings/ai', { enabled: false });
    const status = await call('GET', '/api/ai/status', undefined, student.token);
    assert.deepEqual(status.data, { available: false, message: 'Back at 6 pm.' });
    const off = await call('POST', '/api/ai/chat', { messages: [{ role: 'user', content: 'hi' }] }, student.token);
    assert.equal(off.status, 503);
    assert.equal(off.data.error.message, 'Back at 6 pm.');
    await api('PUT', '/settings/ai', { enabled: true });
    assert.equal((await call('GET', '/api/ai/status', undefined, student.token)).data.message, undefined, 'no note while AI is on');

    const cleared = await api('PUT', '/settings/ai', { instructions: '', offMessage: '', maxTemperature: 1 });
    assert.equal(cleared.data.instructions, '');
    assert.equal(cleared.data.sources.instructions, 'env');
  });

  test('the last-24-hours health numbers count answers and errors', async () => {
    const r = await api('GET', '/settings/ai/health');
    assert.equal(r.status, 200);
    assert.ok(r.data.calls >= 2);
    assert.ok(r.data.errors >= 1);
    assert.ok(r.data.errorRate > 0 && r.data.errorRate <= 1);
    assert.equal(r.data.lastErrorCode, 'http_401');
    assert.equal(typeof r.data.avgLatencyMs, 'number');
  });

  test('overview carries the provider, health and per-model numbers', async () => {
    const r = await api('GET', '/ai/overview');
    assert.equal(r.status, 200);
    assert.equal(typeof r.data.provider, 'string');
    assert.ok(r.data.health.errorsMonth >= 1);
    assert.ok(r.data.health.promptTokens >= 120);
    assert.ok(r.data.byModel.some((m) => m.model === 'model-x'));
  });

  test('reset returns every field to the .env values', async () => {
    const r = await api('DELETE', '/settings/ai');
    assert.equal(r.status, 200);
    assert.equal(r.data.sources.model, 'env');
    assert.equal(r.data.model, config.ai.model);
    assert.equal(r.data.baseUrl, config.ai.baseUrl);
    assert.equal((await pool.query("SELECT 1 FROM app_settings WHERE key = 'ai'")).rowCount, 0);
  });
});

describe('usage by students and teachers', () => {
  test('counts who opened the app, per role, with last seen and active days', async () => {
    const s = await signUp('use-s', 'student');
    const t = await signUp('use-t', 'teacher');
    await call('GET', '/api/me', undefined, s.token);
    await call('GET', '/api/me', undefined, t.token);
    await new Promise((r) => setTimeout(r, 400)); // activity is written after the response

    const students = await api('GET', `/usage/users?role=student&q=${encodeURIComponent(s.email)}`);
    assert.equal(students.status, 200);
    assert.equal(students.data.role, 'student');
    const row = students.data.items.find((x) => x.id === s.id);
    assert.ok(row, 'student listed');
    assert.equal(row.activeDays, 1);
    assert.ok(row.lastActiveAt);
    assert.ok('docs' in row.content);

    const teachers = await api('GET', `/usage/users?role=teacher&q=${encodeURIComponent(t.email)}`);
    const trow = teachers.data.items.find((x) => x.id === t.id);
    assert.ok(trow, 'teacher listed');
    assert.ok('classes' in trow.content);
    assert.ok(!teachers.data.items.some((x) => x.id === s.id), 'roles are not mixed');

// plan / sign-in / activity filters
    const fq = encodeURIComponent(s.email);
    const list = async (extra) => (await api('GET', `/usage/users?role=student&q=${fq}${extra}`)).data.total;
    assert.equal(await list('&plan=free'), 1);
    assert.equal(await list('&plan=max'), 0);
    assert.equal(await list('&signin=password'), 1);
    assert.equal(await list('&signin=google'), 0);
    assert.equal(await list('&activity=active'), 1);
    assert.equal(await list('&activity=inactive'), 0);
    assert.equal(await list('&plan=x&signin=y&activity=z'), 1); // unknown values are ignored

    const d = await detail(s.id);
    assert.ok(d.activity.daysThisWeek >= 1);
    assert.ok(d.activity.lastSeenAt);
  });

  test('overview splits students and teachers and has a daily series', async () => {
    const r = await api('GET', '/usage/overview?days=7');
    assert.equal(r.status, 200);
    assert.equal(r.data.days, 7);
    assert.ok(r.data.students.total >= 1);
    assert.ok(r.data.teachers.total >= 1);
    assert.ok(r.data.students.active.day >= 1);
    assert.equal(r.data.activeByDay.length, 7);
    assert.ok('quiz' in r.data.students.ai && 'tokens' in r.data.teachers.ai);
    assert.ok('docs' in r.data.students.content && 'exams' in r.data.teachers.content);
  });

  test('overview carries two periods of daily numbers for the cards and sparklines', async () => {
    const r = await api('GET', '/usage/overview?days=7');
    for (const role of ['students', 'teachers']) {
      const series = r.data[role].series;
      assert.equal(series.length, 14, `${role}: this period plus the one before`);
      for (const point of series) {
        for (const key of ['day', 'active', 'week', 'made', 'ai']) assert.ok(key in point, `${role}.${key}`);
      }
      assert.ok(series.every((p, i) => i === 0 || p.day > series[i - 1].day), `${role}: oldest first`);
    }
    const today = r.data.students.series.at(-1);
    assert.ok(today.active >= 1 && today.week >= today.active);
  });

  test('exports the usage report as CSV, filtered and audited', async () => {
    const s = await signUp('use-exp', 'student');
    await call('GET', '/api/me', undefined, s.token);
    await new Promise((r) => setTimeout(r, 400));

    const raw = (path, token = admin.token) =>
      fetch(`${base}/api/admin${path}`, { headers: token ? { authorization: `Bearer ${token}` } : {} });
    const res = await raw(`/usage/export?role=student&days=30&q=${encodeURIComponent(s.email)}`);
    assert.equal(res.status, 200);
    assert.match(res.headers.get('content-type'), /text\/csv/);
    assert.match(res.headers.get('content-disposition'), /studybuddy-usage-students-30d/);
    const bytes = Buffer.from(await res.arrayBuffer());
    assert.deepEqual([...bytes.subarray(0, 3)], [0xef, 0xbb, 0xbf], 'BOM for Excel'); // text() would strip it
    const lines = bytes.subarray(3).toString('utf8').trim().split(/\r?\n/);
    assert.match(lines[0], /^name,email,plan,joined,last_active,days_active_of_30,ai_quizzes,ai_chat,ai_tokens,docs,flashcards/);
    assert.equal(lines.length, 2, 'only the searched student');
    assert.ok(lines[1].includes(s.email));

    const teachers = await (await raw(`/usage/export?role=teacher&days=7&q=${encodeURIComponent(s.email)}`)).text();
    assert.match(teachers, /classes,exams,lesson_plans,pupils/);
    assert.ok(!teachers.includes(s.email), 'roles are not mixed');

    const log = await api('GET', '/audit?action=usage.export');
    assert.ok(log.data.items.some((x) => x.action === 'usage.export'), 'the export is audited');
    assert.equal((await raw('/usage/export', null)).status, 401);
  });

  test('AI usage per person shows calls and tokens; unknown sorts and ranges fall back', async () => {
    const r = await api('GET', '/usage/users?role=student&sort=ai&days=30&pageSize=100&q=aiset');
    assert.equal(r.status, 200);
    const user = r.data.items.find((x) => x.email.includes('+aiset@'));
    assert.ok(user, 'the AI test user is listed');
    assert.equal(user.ai.chat, 1);
    assert.equal(user.ai.tokens, 150);
    assert.equal((await api('GET', '/usage/users?sort=nope&days=999')).status, 200);
  });

  test('the new endpoints are admin-only', async () => {
    for (const path of ['/usage/overview', '/usage/users', '/settings/ai', '/settings/ai/health', '/ai/calls']) {
      assert.equal((await call('GET', `/api/admin${path}`)).status, 401, path);
    }
    assert.equal((await call('PUT', '/api/admin/settings/ai', { enabled: false })).status, 401);
  });
});

describe('users page: summary, export, invite, reset', () => {
  let a;
  let b;
  before(async () => {
    a = await signUp('upg1');
    b = await signUp('upg2');
    await pool.query("UPDATE users SET email_verified = false, name = '=HYPERLINK(\"http://x\")' WHERE id = $1", [b.id]);
  });
  const csv = async (query = '') => {
    const res = await fetch(`${base}/api/admin/users/export${query}`, { headers: { authorization: `Bearer ${admin.token}` } });
    const text = await res.text();
    return { res, lines: (text.startsWith(String.fromCharCode(0xfeff)) ? text.slice(1) : text).trim().split('\r\n') };
  };

  test('summary has the headline counts and needs an admin', async () => {
    const { status, data } = await api('GET', '/users/summary');
    assert.equal(status, 200);
    for (const k of ['total', 'active', 'unverified', 'suspended', 'newWeek', 'max']) assert.equal(typeof data[k], 'number', k);
    assert.ok(data.unverified >= 1 && data.newWeek >= 2 && data.active >= 1);
    assert.equal((await call('GET', '/api/admin/users/summary')).status, 401);
  });

  test('export honours filters and selected ids, defuses formulas, and is audited', async () => {
    const { res, lines } = await csv(`?q=${encodeURIComponent(`${tag}+upg`)}&sort=oldest`);
    assert.equal(res.status, 200);
    assert.match(res.headers.get('content-type'), /text\/csv/);
    assert.match(res.headers.get('content-disposition'), /studybuddy-users-\d{4}-\d{2}-\d{2}\.csv/);
    assert.equal(lines[0], 'id,name,email,role,plan,status,joined,last_active');
    assert.equal(lines.length, 3);
    const rowB = lines.find((l) => l.includes(b.email));
    assert.ok(rowB.includes('"\'=HYPERLINK(""http://x"")"'), 'a leading = is defused');
    assert.ok(rowB.includes('"Unverified"'));
    assert.ok(lines.find((l) => l.includes(a.email)).includes('"Active"'));

    const picked = await csv(`?ids=${a.id}`);
    assert.equal(picked.lines.length, 2);
    assert.ok(picked.lines[1].includes(a.email));
    assert.equal((await csv('?ids=not-a-uuid,------------------------------------')).lines.length, 1, 'junk ids match nothing');

    const log = await api('GET', `/audit?action=users.export&q=${encodeURIComponent(tag)}`);
    assert.ok(log.data.items.length >= 2);
    assert.equal((await call('GET', '/api/admin/users/export')).status, 401);
  });

  test('invite refuses an existing account and otherwise records the invitation', async () => {
    assert.equal((await api('POST', '/users/invite', { email: a.email, role: 'student' })).status, 409);
    assert.equal((await api('POST', '/users/invite', { email: 'nope', role: 'student' })).status, 400);
    const fresh = `${tag}+invited@studybuddy.test`;
    const ok = await api('POST', '/users/invite', { email: fresh, role: 'teacher' });
    assert.equal(ok.status, 201);
    assert.equal(ok.data.ok, true);
    const log = await api('GET', `/audit?action=user.invite&q=${encodeURIComponent(fresh)}`);
    assert.equal(log.data.items.length, 1);
    assert.equal((await pool.query('SELECT 1 FROM users WHERE email = $1', [fresh])).rowCount, 0, 'no account is created');
    assert.equal((await call('POST', '/api/admin/users/invite', { email: fresh, role: 'student' })).status, 401);
  });

  test('send-reset needs a verified email, then mails a code that works', async () => {
    assert.equal((await api('POST', `/users/${b.id}/send-reset`)).status, 409);
    const ok = await api('POST', `/users/${a.id}/send-reset`);
    assert.equal(ok.status, 200);
    assert.equal(ok.data.ok, true);
    if (ok.data.devCode) {
      const verified = await call('POST', '/api/auth/verify-reset', { email: a.email, code: ok.data.devCode });
      assert.equal(verified.status, 200);
      const reset = await call('POST', '/api/auth/reset', { resetToken: verified.data.resetToken, password: 'a brand new passphrase' });
      assert.equal(reset.status, 200);
    }
    const log = await api('GET', `/audit?action=user.send_reset&q=${encodeURIComponent(a.email)}`);
    assert.equal(log.data.items.length, 1);
    assert.equal((await api('POST', '/users/00000000-0000-4000-8000-000000000000/send-reset')).status, 404);
  });
});
