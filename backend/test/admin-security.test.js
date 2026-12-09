// Admin panel security (two-step sign-in, admin accounts, IP allowlist), the feedback inbox, the revenue report,
// scheduled announcements and housekeeping. Uses throwaway accounts (tagged below) and removes them.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { resetLimits } from '../src/lib/ratelimit.js';
import { pool } from '../src/lib/db.js';
import { hashPassword } from '../src/lib/security.js';
import { clearSecurityCache, cleanEntry, ipAllowed } from '../src/lib/admin/security.js';
import { base32Encode, codeAt, stepAt, verifyCode } from '../src/lib/admin/twoFactor.js';
import { purgeOldAiUsage, runMaintenance } from '../src/lib/maintenance.js';

const tag = `sec${Date.now()}`;
const password = 'correct horse battery';
let base;
let server;
let main; // { email, token, id }

async function call(method, path, body, token, headers = {}) {
  const res = await fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: res.status, data: await res.json().catch(() => ({})) };
}
const api = (method, path, body, token = main.token, headers) => call(method, `/api/admin${path}`, body, token, headers);

async function makeAdmin(label, pw = password) {
  const email = `${tag}+${label}@studybuddy.test`;
  const { rows } = await pool.query('INSERT INTO admins (email, password_hash, name) VALUES ($1, $2, $3) RETURNING id', [
    email,
    await hashPassword(pw),
    `Admin ${label}`,
  ]);
  return { email, id: rows[0].id };
}
// The sign-in limit (20 per IP per 15 minutes) would trip over this file's many sign-ins.
const login = async (email, pw = password, headers) => {
  await resetLimits('admin-login:');
  return call('POST', '/api/admin/auth/login', { email, password: pw }, null, headers);
};

async function signUp(label, role = 'student') {
  const email = `${tag}+${label}@studybuddy.test`;
  const reg = await call('POST', '/api/auth/register', { email, password, name: `User ${label}`, role });
  assert.equal(reg.status, 201);
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  assert.equal(ver.status, 200);
  return { email, id: ver.data.user.id, token: ver.data.accessToken };
}

/** Current code for a base32 secret, one step ahead of [after] when given (codes are single-use). */
const codeFor = (secret, offset = 0) => codeAt(secret, stepAt() + offset);

let savedSecurity;
before(async () => {
  await resetLimits('admin-login:');
  await resetLimits('feedback:');
  savedSecurity = (await pool.query("SELECT value FROM app_settings WHERE key = 'admin_security'")).rows[0] ?? null;
  await pool.query("DELETE FROM app_settings WHERE key = 'admin_security'");
  clearSecurityCache();
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
  const m = await makeAdmin('main');
  const res = await login(m.email);
  assert.equal(res.status, 200);
  main = { ...m, token: res.data.token };
});

after(async () => {
  await pool.query("DELETE FROM app_settings WHERE key = 'admin_security'");
  if (savedSecurity) {
    await pool.query("INSERT INTO app_settings (key, value) VALUES ('admin_security', $1)", [JSON.stringify(savedSecurity.value)]);
  }
  clearSecurityCache();
  await pool.query("DELETE FROM app_settings WHERE key = 'retention'");
  await pool.query('DELETE FROM users WHERE email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admins WHERE email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admin_audit_log WHERE admin_email LIKE $1', [`${tag}+%`]);
  await pool.query("DELETE FROM admin_announcements WHERE title LIKE $1", [`${tag}%`]);
  server.close();
  await pool.end();
});

describe('two-step sign-in', () => {
  test('TOTP matches the RFC 6238 test vectors and refuses replays', () => {
    const secret = base32Encode(Buffer.from('12345678901234567890'));
    assert.equal(codeAt(secret, Math.floor(59 / 30)), '287082');
    assert.equal(codeAt(secret, Math.floor(1111111109 / 30)), '081804');
    assert.equal(codeAt(secret, Math.floor(20000000000 / 30)), '353130');
    const now = Date.now();
    const step = stepAt(now);
    assert.equal(verifyCode(secret, codeAt(secret, step), { now }), step);
    assert.equal(verifyCode(secret, codeAt(secret, step - 1), { now }), step - 1, 'one step of clock drift is fine');
    assert.equal(verifyCode(secret, codeAt(secret, step - 3), { now }), null);
    assert.equal(verifyCode(secret, codeAt(secret, step), { now, lastStep: step }), null, 'a used code cannot be replayed');
    assert.equal(verifyCode(secret, 'abc', { now }), null);
  });

  test('setup → enable → sign-in needs a code; recovery codes work once; disable needs password and code', async () => {
    const a = await makeAdmin('tfa');
    let token = (await login(a.email)).data.token;
    assert.equal((await api('GET', '/auth/2fa', undefined, token)).data.enabled, false);

    const setup = await api('POST', '/auth/2fa/setup', {}, token);
    assert.equal(setup.status, 200);
    assert.match(setup.data.otpauthUrl, /^otpauth:\/\/totp\/StudyBuddy%20Admin%3A.+\?secret=[A-Z2-7]+&issuer=StudyBuddy\+Admin/);
    const secret = setup.data.secret;
    const stored = (await pool.query('SELECT totp_secret_enc FROM admins WHERE id = $1', [a.id])).rows[0].totp_secret_enc;
    assert.ok(stored.startsWith('v1:') && !stored.includes(secret), 'the secret is stored encrypted');

    assert.equal((await api('POST', '/auth/2fa/enable', { code: '000000' }, token)).data.error.code, 'invalid_code');
    const enable = await api('POST', '/auth/2fa/enable', { code: codeFor(secret, -1) }, token);
    assert.equal(enable.status, 200);
    assert.equal(enable.data.recoveryCodes.length, 10);
    const [recovery, recovery2] = enable.data.recoveryCodes;

    // Password alone no longer signs in.
    const step1 = await login(a.email);
    assert.equal(step1.status, 200);
    assert.equal(step1.data.twoFactor, true);
    assert.equal(step1.data.token, undefined);
    const wrong = await call('POST', '/api/admin/auth/login/verify', { ticket: step1.data.ticket, code: '123456' });
    assert.equal(wrong.status, 401);
    assert.equal(wrong.data.error.code, 'invalid_code');
    const forged = await call('POST', '/api/admin/auth/login/verify', { ticket: main.token, code: codeFor(secret) });
    assert.equal(forged.data.error.code, 'ticket_expired', 'a session token is not a sign-in ticket');

    const ok = await call('POST', '/api/admin/auth/login/verify', { ticket: step1.data.ticket, code: codeFor(secret) });
    assert.equal(ok.status, 200);
    assert.ok(ok.data.token);
    assert.equal(ok.data.admin.twoFactor, true);
    const replay = await call('POST', '/api/admin/auth/login/verify', { ticket: step1.data.ticket, code: codeFor(secret) });
    assert.equal(replay.status, 401, 'the same code cannot sign in twice');
    token = ok.data.token;

    const viaRecovery = await call('POST', '/api/admin/auth/login/verify', { ticket: (await login(a.email)).data.ticket, code: recovery.toUpperCase() });
    assert.equal(viaRecovery.status, 200);
    assert.equal(viaRecovery.data.recoveryCodesLeft, 9);
    const again = await call('POST', '/api/admin/auth/login/verify', { ticket: (await login(a.email)).data.ticket, code: recovery });
    assert.equal(again.data.error.code, 'invalid_code', 'a recovery code works once');

    const row = (await pool.query('SELECT last_login_ip FROM admins WHERE id = $1', [a.id])).rows[0];
    assert.ok(row.last_login_ip);

    assert.equal((await api('POST', '/auth/2fa/disable', { password: 'nope', code: recovery2 }, token)).status, 401);
    const off = await api('POST', '/auth/2fa/disable', { password, code: recovery2 }, token);
    assert.equal(off.data.enabled, false);
    assert.ok((await login(a.email)).data.token, 'password alone works again');

    const actions = (await pool.query('SELECT action FROM admin_audit_log WHERE admin_email = $1', [a.email])).rows.map((r) => r.action);
    for (const act of ['admin.2fa.enable', 'admin.2fa.disable', 'admin.login']) assert.ok(actions.includes(act), act);
  });
});

describe('admin accounts', () => {
  test('create with a temporary password that must be changed; disable, reset and remove with safety rules', async () => {
    const created = await api('POST', '/admins', { email: `${tag}+new@studybuddy.test`, name: 'New Admin' });
    assert.equal(created.status, 201);
    const temp = created.data.temporaryPassword;
    assert.equal(temp.length, 16);
    assert.equal(created.data.admin.mustChangePassword, true);
    assert.equal((await api('POST', '/admins', { email: `${tag}+NEW@studybuddy.test` })).data.error.code, 'email_taken');

    const first = await login(`${tag}+new@studybuddy.test`, temp);
    assert.equal(first.data.admin.mustChangePassword, true);
    const blocked = await api('GET', '/stats', undefined, first.data.token);
    assert.equal(blocked.status, 403);
    assert.equal(blocked.data.error.code, 'password_change_required');
    assert.equal((await api('GET', '/auth/me', undefined, first.data.token)).status, 200, 'the auth routes stay open');
    const changed = await api('POST', '/auth/password', { currentPassword: temp, newPassword: 'a brand new passphrase' }, first.data.token);
    assert.equal(changed.status, 200);
    assert.equal(changed.data.admin.mustChangePassword, false);
    assert.equal((await api('GET', '/stats', undefined, changed.data.token)).status, 200);

    const list = await api('GET', '/admins');
    const mine = list.data.admins.find((x) => x.isYou);
    assert.equal(mine.email, main.email);
    const other = list.data.admins.find((x) => x.email === `${tag}+new@studybuddy.test`);
    assert.ok(other.lastLoginAt);

    // Self-protection.
    assert.equal((await api('PATCH', `/admins/${main.id}`, { disabled: true })).data.error.code, 'self');
    assert.equal((await api('DELETE', `/admins/${main.id}`, { confirmEmail: main.email })).data.error.code, 'self');
    assert.equal((await api('POST', `/admins/${main.id}/reset-password`)).data.error.code, 'self');

    // Disabling ends their session at once.
    const off = await api('PATCH', `/admins/${other.id}`, { disabled: true });
    assert.equal(off.data.admin.disabled, true);
    assert.equal((await api('GET', '/auth/me', undefined, changed.data.token)).status, 401);
    await api('PATCH', `/admins/${other.id}`, { disabled: false });

    const reset = await api('POST', `/admins/${other.id}/reset-password`);
    assert.equal(reset.data.temporaryPassword.length, 16);
    assert.equal((await login(`${tag}+new@studybuddy.test`, 'a brand new passphrase')).status, 401);
    assert.equal((await login(`${tag}+new@studybuddy.test`, reset.data.temporaryPassword)).data.admin.mustChangePassword, true);

    assert.equal((await api('DELETE', `/admins/${other.id}`, { confirmEmail: 'wrong@x.com' })).data.error.code, 'confirm_mismatch');
    assert.equal((await api('DELETE', `/admins/${other.id}`, { confirmEmail: other.email })).status, 200);

    const actions = (await pool.query('SELECT action FROM admin_audit_log WHERE admin_email = $1', [main.email])).rows.map((r) => r.action);
    for (const act of ['admin.create', 'admin.disable', 'admin.enable', 'admin.password_reset', 'admin.delete']) assert.ok(actions.includes(act), act);
  });

  test('reset-2fa turns another admin’s two-step sign-in off', async () => {
    const a = await makeAdmin('lostphone');
    await pool.query("UPDATE admins SET totp_enabled_at = now(), totp_secret_enc = 'v1:x:y:z', recovery_codes = '[\"h\"]' WHERE id = $1", [a.id]);
    assert.equal((await login(a.email)).data.twoFactor, true);
    assert.equal((await api('POST', `/admins/${a.id}/reset-2fa`)).status, 200);
    assert.ok((await login(a.email)).data.token);
  });
});

describe('panel-wide security rules', () => {
  test('allowlist entries are validated and matched, including CIDR and IPv4-mapped IPv6', () => {
    assert.equal(cleanEntry(' 203.0.113.7 '), '203.0.113.7');
    assert.equal(cleanEntry('203.0.113.0/24'), '203.0.113.0/24');
    assert.equal(cleanEntry('2001:db8::/32'), '2001:db8::/32');
    assert.throws(() => cleanEntry('203.0.113.0/33'));
    assert.throws(() => cleanEntry('example.com'));
    assert.equal(ipAllowed('203.0.113.50', ['203.0.113.0/24']), true);
    assert.equal(ipAllowed('::ffff:203.0.113.50', ['203.0.113.0/24']), true);
    assert.equal(ipAllowed('198.51.100.1', ['203.0.113.0/24']), false);
    assert.equal(ipAllowed('198.51.100.1', []), true, 'an empty list allows everyone');
  });

  test('the IP allowlist refuses other networks and never locks out the admin saving it', async () => {
    const view = await api('GET', '/security');
    assert.equal(view.status, 200);
    assert.deepEqual(view.data.ipAllowlist, []);
    const mine = { 'x-real-ip': '203.0.113.9' };
    const lockout = await api('PUT', '/security', { ipAllowlist: ['198.51.100.0/24'] }, main.token, mine);
    assert.equal(lockout.data.error.code, 'would_lock_out');
    const saved = await api('PUT', '/security', { ipAllowlist: ['203.0.113.0/24'] }, main.token, mine);
    assert.deepEqual(saved.data.ipAllowlist, ['203.0.113.0/24']);
    assert.equal(saved.data.yourIp, '203.0.113.9');
    try {
      assert.equal((await api('GET', '/stats', undefined, main.token, mine)).status, 200);
      const elsewhere = await api('GET', '/stats', undefined, main.token, { 'x-real-ip': '198.51.100.4' });
      assert.equal(elsewhere.status, 403);
      assert.equal(elsewhere.data.error.code, 'ip_not_allowed');
      assert.equal((await login(main.email, password, { 'x-real-ip': '198.51.100.4' })).data.error.code, 'ip_not_allowed');
    } finally {
      assert.equal((await api('PUT', '/security', { ipAllowlist: [] }, main.token, mine)).status, 200);
    }
  });

  test('requiring two-step sign-in: refused until you have it, then others must set it up first', async () => {
    assert.equal((await api('PUT', '/security', { requireTwoFactor: true })).data.error.code, 'two_factor_needed');
    const boss = await makeAdmin('boss');
    let bossToken = (await login(boss.email)).data.token;
    const setup = await api('POST', '/auth/2fa/setup', {}, bossToken);
    await api('POST', '/auth/2fa/enable', { code: codeFor(setup.data.secret, -1) }, bossToken);
    const t = await login(boss.email);
    bossToken = (await call('POST', '/api/admin/auth/login/verify', { ticket: t.data.ticket, code: codeFor(setup.data.secret) })).data.token;
    const on = await api('PUT', '/security', { requireTwoFactor: true }, bossToken);
    assert.equal(on.data.requireTwoFactor, true);
    try {
      const plain = await makeAdmin('plain');
      const res = await login(plain.email);
      assert.equal(res.data.setupTwoFactor, true);
      const refused = await api('GET', '/stats', undefined, res.data.token);
      assert.equal(refused.data.error.code, 'two_factor_required');
      assert.equal((await api('POST', '/auth/2fa/setup', {}, res.data.token)).status, 200, 'setup stays reachable');
      assert.equal((await api('POST', '/auth/2fa/disable', { password, code: '000000' }, bossToken)).data.error.code, 'two_factor_required');
    } finally {
      await api('PUT', '/security', { requireTwoFactor: false }, bossToken);
    }
  });
});

describe('feedback inbox', () => {
  test('the app sends feedback; admins list, filter, mark and reply (the reply arrives as a notification)', async () => {
    const user = await signUp('fb');
    assert.equal((await call('POST', '/api/feedback', { category: 'bug', message: 'hi' }, user.token)).data.error.code, 'invalid_field');
    assert.equal((await call('POST', '/api/feedback', { category: 'nope', message: 'A real message' }, user.token)).status, 400);
    assert.equal((await call('POST', '/api/feedback', { category: 'bug', message: 'x' })).status, 401);
    const sent = await call('POST', '/api/feedback', { category: 'bug', message: `${tag} The flashcards screen freezes`, appVersion: '1.4.6', platform: 'android' }, user.token);
    assert.equal(sent.status, 201);
    assert.ok(sent.data.id);

    const list = await api('GET', `/feedback?q=${tag}&category=bug`);
    assert.equal(list.data.items.length, 1);
    const item = list.data.items[0];
    assert.equal(item.email, user.email);
    assert.equal(item.status, 'new');
    assert.equal(item.platform, 'android');
    assert.ok(list.data.summary.new >= 1);

    assert.equal((await api('PATCH', `/feedback/${item.id}`, { status: 'read' })).data.item.status, 'read');
    const reply = await api('POST', `/feedback/${item.id}/reply`, { message: 'Thanks! Fixed in the next update.' });
    assert.equal(reply.data.item.status, 'resolved');
    assert.equal(reply.data.item.repliedBy, main.email);
    const notes = await call('GET', '/api/notifications', undefined, user.token);
    const note = (notes.data.items ?? notes.data).find?.((n) => n.id === `fb-${item.id}`);
    assert.ok(note, 'the reply is in the app’s notifications');
    assert.equal(note.body, 'Thanks! Fixed in the next update.');
    assert.equal((await api('GET', '/feedback', undefined, user.token)).status, 401, 'app tokens cannot read the inbox');
  });

  test('feedback is rate limited per account', async () => {
    const user = await signUp('fbflood');
    let last;
    for (let i = 0; i < 11; i++) last = await call('POST', '/api/feedback', { category: 'idea', message: `${tag} idea number ${i}` }, user.token);
    assert.equal(last.status, 429);
  });
});

describe('revenue report', () => {
  test('counts new paying customers, cancellations, refunds, churn and trial conversion; admin grants excluded', async () => {
    const before = (await api('GET', '/revenue?days=30')).data;
    const buyer = await signUp('buyer');
    const quitter = await signUp('quitter');
    const trialist = await signUp('trialist');
    const ev = (user, source, type, subtype = null, extra = {}) =>
      pool.query(
        `INSERT INTO subscription_events (user_id, source, event_key, type, subtype, amount_cents, currency, created_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7, COALESCE($8, now()))`,
        [user.id, source, `${tag}:${Math.random()}`, type, subtype, extra.cents ?? null, extra.currency ?? null, extra.at ?? null],
      );
    await ev(buyer, 'stripe', 'CHECKOUT_CONFIRMED');
    await ev(quitter, 'client', 'CLIENT_TRANSACTION', null, { at: new Date(Date.now() - 200 * 86_400_000) }); // an old customer
    await ev(quitter, 'apple_notification', 'DID_CHANGE_RENEWAL_STATUS', 'AUTO_RENEW_DISABLED');
    await ev(quitter, 'apple_notification', 'EXPIRED', 'VOLUNTARY');
    await ev(buyer, 'stripe_event', 'charge.refunded', 'PARTIAL', { cents: 150, currency: 'usd' });
    await ev(buyer, 'admin', 'ADMIN_GRANT', 'pro');
    // A trial that finished and converted.
    await pool.query(
      `INSERT INTO subscriptions (user_id, trial_started_at, trial_ends_at) VALUES ($1, now() - interval '5 days', now() - interval '2 days')
       ON CONFLICT (user_id) DO UPDATE SET trial_started_at = EXCLUDED.trial_started_at, trial_ends_at = EXCLUDED.trial_ends_at`,
      [trialist.id],
    );
    await ev(trialist, 'stripe', 'CHECKOUT_CONFIRMED');

    const r = (await api('GET', '/revenue?days=30')).data;
    assert.equal(r.days, 30);
    assert.equal(r.period.newPaid - before.period.newPaid, 2, 'buyer and trialist; the quitter paid long ago');
    assert.equal(r.period.cancelled - before.period.cancelled, 1);
    assert.equal(r.period.ended - before.period.ended, 1);
    assert.equal(r.period.refunds - before.period.refunds, 1);
    const usd = (x) => x.period.refundAmounts.find((a) => a.currency === 'USD')?.cents ?? 0;
    assert.equal(usd(r) - usd(before), 150);
    assert.equal(r.trials.converted - before.trials.converted, 1);
    assert.ok(r.trials.conversionRate > 0);
    assert.equal(r.daily.length, 30);
    assert.ok(r.recent.some((e) => e.kind === 'refund' && e.user?.email === buyer.email));
    assert.equal((await api('GET', '/revenue?days=7')).data.days, 30, 'unknown ranges fall back');
  });
});

describe('scheduled announcements and housekeeping', () => {
  test('a scheduled announcement waits, can be cancelled, and is sent by the maintenance job when due', async () => {
    const user = await signUp('ann');
    const tooSoon = await api('POST', '/announcements', { title: `${tag} soon`, audience: 'user', userId: user.id, scheduledAt: new Date().toISOString() });
    assert.equal(tooSoon.data.error.code, 'invalid_field');
    const later = new Date(Date.now() + 3600_000).toISOString();
    const a = await api('POST', '/announcements', { title: `${tag} later`, body: 'Hello', audience: 'user', userId: user.id, scheduledAt: later });
    assert.equal(a.status, 201);
    assert.equal(a.data.status, 'scheduled');
    const b = await api('POST', '/announcements', { title: `${tag} cancel me`, audience: 'user', userId: user.id, scheduledAt: later });
    assert.equal((await api('DELETE', `/announcements/${b.data.id}`)).status, 200);
    assert.equal((await api('DELETE', `/announcements/${b.data.id}`)).data.error.code, 'not_scheduled');

    const list = await api('GET', '/announcements?status=scheduled');
    assert.ok(list.data.items.some((x) => x.id === a.data.id && x.scheduledAt));
    assert.ok(list.data.scheduled >= 1);

    // Time passes.
    await pool.query("UPDATE admin_announcements SET scheduled_at = now() - interval '1 minute' WHERE id = ANY($1)", [[a.data.id, b.data.id]]);
    const ran = await runMaintenance({ force: true, jobs: ['announcements'] });
    assert.ok(ran.announcements.sent >= 1);
    const rows = (await pool.query('SELECT id, status, recipients, sent_at FROM admin_announcements WHERE id = ANY($1) ORDER BY id', [[a.data.id, b.data.id]])).rows;
    assert.equal(rows[0].status, 'sent');
    assert.equal(rows[0].recipients, 1);
    assert.equal(rows[1].status, 'cancelled', 'cancelled ones are never sent');
    const notes = await call('GET', '/api/notifications', undefined, user.token);
    assert.ok((notes.data.items ?? notes.data).some?.((n) => n.id === `adm-${a.data.id}`));
    // Sending now still works and is marked sent.
    const now = await api('POST', '/announcements', { title: `${tag} now`, audience: 'user', userId: user.id });
    assert.equal(now.data.status, 'sent');
    assert.equal(now.data.recipients, 1);
  });

  test('AI usage retention: validated setting, old rows deleted, this month kept', async () => {
    const user = await signUp('ret');
    assert.equal((await api('PUT', '/maintenance', { aiUsageDays: 10 })).data.error.code, 'invalid_field');
    const saved = await api('PUT', '/maintenance', { aiUsageDays: 40 });
    assert.equal(saved.data.retention.aiUsageDays, 40);
    assert.equal(saved.data.retention.source, 'panel');
    await pool.query(
      `INSERT INTO ai_usage_events (user_id, kind, created_at) VALUES ($1,'chat', now() - interval '60 days'), ($1,'chat', now() - interval '5 days')`,
      [user.id],
    );
    const out = await purgeOldAiUsage();
    assert.ok(out.deleted >= 1);
    const left = (await pool.query('SELECT count(*)::int AS n FROM ai_usage_events WHERE user_id = $1', [user.id])).rows[0].n;
    assert.equal(left, 1);
    const run = await api('POST', '/maintenance/run');
    assert.equal(run.status, 200);
    assert.ok(run.data.jobs.retention.lastRunAt);
    assert.equal((await api('PUT', '/maintenance', { aiUsageDays: 0 })).data.retention.aiUsageDays, 0, '0 keeps everything');
  });

  test('the cron route needs CRON_SECRET', async () => {
    const saved = process.env.CRON_SECRET;
    try {
      delete process.env.CRON_SECRET;
      assert.equal((await call('GET', '/api/cron/maintenance')).status, 401);
      process.env.CRON_SECRET = 'test-cron-secret';
      assert.equal((await call('GET', '/api/cron/maintenance', undefined, 'wrong')).status, 401);
      const ok = await call('GET', '/api/cron/maintenance', undefined, 'test-cron-secret');
      assert.equal(ok.status, 200);
      assert.equal(ok.data.ok, true);
    } finally {
      if (saved === undefined) delete process.env.CRON_SECRET;
      else process.env.CRON_SECRET = saved;
    }
  });

  test('test accounts are counted and removed on confirmation (never the admin doing it)', async () => {
    await signUp('cleanup');
    await makeAdmin('cleanupadmin');
    const view = await api('GET', '/maintenance');
    assert.ok(view.data.testAccounts.users >= 1);
    assert.ok(view.data.testAccounts.admins >= 1);
    assert.equal((await api('POST', '/maintenance/test-accounts', { confirm: 'yes' })).data.error.code, 'confirm_mismatch');
    const done = await api('POST', '/maintenance/test-accounts', { confirm: 'DELETE' });
    assert.ok(done.data.removed.users >= 1);
    assert.equal(done.data.testAccounts.users, 0);
    assert.equal(done.data.testAccounts.admins, 0);
    assert.equal((await api('GET', '/auth/me')).status, 200, 'the caller is kept');
  });
});
