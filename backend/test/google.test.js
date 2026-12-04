// Sign in with Google against the configured database, with Google's token
// verification replaced by a fake. Creates throwaway accounts and deletes them.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';

process.env.GOOGLE_CLIENT_IDS = 'test-client.apps.googleusercontent.com';
// No real email: with SMTP off the API returns one-time codes in the response (dev mode).
process.env.SMTP_HOST = '';
const { createApp } = await import('./helpers/app.mjs');
const { pool } = await import('../src/lib/db.js');
const { setGoogleVerifier } = await import('../src/lib/google.js');

const stamp = Date.now();
const newcomer = { sub: `g-new-${stamp}`, email: `g.new+${stamp}@studybuddy.test`, name: 'Nadia Khan' };
const existing = { sub: `g-old-${stamp}`, email: `g.old+${stamp}@studybuddy.test`, name: 'Old Name' };
const squatted = { sub: `g-sq-${stamp}`, email: `g.squat+${stamp}@studybuddy.test`, name: 'Real Owner' };
const emails = [newcomer.email, existing.email, squatted.email];
let base;
let server;

// The "ID token" is just JSON the fake verifier understands.
const tokenFor = (id, extra = {}) =>
  JSON.stringify({ sub: id.sub, email: id.email, name: id.name, email_verified: true, ...extra }).padEnd(40, ' ');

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

before(async () => {
  setGoogleVerifier(async (idToken) => {
    try {
      return JSON.parse(idToken);
    } catch {
      throw new Error('bad signature');
    }
  });
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  await pool.query('DELETE FROM users WHERE lower(email) = ANY($1)', [emails]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('POST /api/auth/google', () => {
  test('rejects a token Google does not vouch for', async () => {
    const r = await call('POST', '/api/auth/google', { idToken: 'x'.repeat(40) });
    assert.equal(r.status, 401);
    assert.equal(r.data.error.code, 'google_invalid_token');
    assert.equal((await call('POST', '/api/auth/google', {})).status, 400);
  });

  test('rejects an unverified Google email', async () => {
    const r = await call('POST', '/api/auth/google', {
      idToken: tokenFor(newcomer, { email_verified: false }),
    });
    assert.equal(r.status, 401);
    assert.equal(r.data.error.code, 'google_unverified');
  });

  test('a new address is asked for a role instead of silently getting one', async () => {
    const r = await call('POST', '/api/auth/google', { idToken: tokenFor(newcomer) });
    assert.equal(r.status, 409);
    assert.equal(r.data.error.code, 'role_required');
    assert.equal(r.data.email, newcomer.email);
    assert.equal(r.data.name, 'Nadia Khan');
    const { rowCount } = await pool.query('SELECT 1 FROM users WHERE lower(email) = $1', [newcomer.email]);
    assert.equal(rowCount, 0);
  });

  test('a bad role is refused', async () => {
    const r = await call('POST', '/api/auth/google', { idToken: tokenFor(newcomer), role: 'admin' });
    assert.equal(r.status, 400);
  });

  let session;
  test('creates a verified, password-less account with the chosen role', async () => {
    const r = await call('POST', '/api/auth/google', { idToken: tokenFor(newcomer), role: 'teacher' });
    assert.equal(r.status, 200);
    assert.equal(r.data.user.email, newcomer.email);
    assert.equal(r.data.user.role, 'teacher');
    assert.equal(r.data.user.name, 'Nadia Khan');
    assert.equal(r.data.user.emailVerified, true);
    assert.equal(r.data.user.hasPassword, false);
    assert.equal(r.data.user.googleLinked, true);
    session = r.data;
    const me = await call('GET', '/api/me', undefined, session.accessToken);
    assert.equal(me.status, 200);
  });

  test('signing in again returns the same account and ignores a different role', async () => {
    const r = await call('POST', '/api/auth/google', { idToken: tokenFor(newcomer), role: 'student' });
    assert.equal(r.status, 200);
    assert.equal(r.data.user.id, session.user.id);
    assert.equal(r.data.user.role, 'teacher');
  });

  test('a Google-only account cannot use password login or change a password it does not have', async () => {
    const login = await call('POST', '/api/auth/login', { email: newcomer.email, password: 'whatever123' });
    assert.equal(login.status, 401);
    const change = await call(
      'POST',
      '/api/me/password',
      { currentPassword: '', newPassword: 'brand new pass' },
      session.accessToken,
    );
    assert.equal(change.status, 400);
    assert.equal(change.data.error.code, 'no_password');
  });

  test('"Forgot password" lets a Google account add a password', async () => {
    const forgot = await call('POST', '/api/auth/forgot', { email: newcomer.email });
    assert.match(forgot.data.devCode, /^\d{6}$/);
    const verify = await call('POST', '/api/auth/verify-reset', {
      email: newcomer.email,
      code: forgot.data.devCode,
    });
    assert.equal(verify.status, 200);
    const reset = await call('POST', '/api/auth/reset', {
      resetToken: verify.data.resetToken,
      password: 'a brand new pass',
    });
    assert.equal(reset.status, 200);
    const login = await call('POST', '/api/auth/login', { email: newcomer.email, password: 'a brand new pass' });
    assert.equal(login.status, 200);
    assert.equal(login.data.user.hasPassword, true);
    assert.equal(login.data.user.googleLinked, true);
  });

  test('links to an existing verified account with the same email', async () => {
    const reg = await call('POST', '/api/auth/register', {
      email: existing.email,
      password: 'correct horse battery',
      name: 'Pw User',
      role: 'student',
    });
    await call('POST', '/api/auth/verify-email', { email: existing.email, code: reg.data.devCode });

    const r = await call('POST', '/api/auth/google', { idToken: tokenFor(existing) });
    assert.equal(r.status, 200);
    assert.equal(r.data.user.role, 'student');
    assert.equal(r.data.user.name, 'Pw User'); // the existing profile wins
    assert.equal(r.data.user.googleLinked, true);
    assert.equal(r.data.user.hasPassword, true);

    const login = await call('POST', '/api/auth/login', {
      email: existing.email,
      password: 'correct horse battery',
    });
    assert.equal(login.status, 200);
  });

  test('a different Google account cannot take over an email that is already linked', async () => {
    const r = await call('POST', '/api/auth/google', {
      idToken: tokenFor({ ...existing, sub: `other-${stamp}` }),
    });
    assert.equal(r.status, 409);
    assert.equal(r.data.error.code, 'google_conflict');
  });

  test('linking an unverified sign-up drops the unverified password', async () => {
    await call('POST', '/api/auth/register', {
      email: squatted.email,
      password: 'squatter chosen pass',
      name: 'Squatter',
      role: 'student',
    });
    const r = await call('POST', '/api/auth/google', { idToken: tokenFor(squatted) });
    assert.equal(r.status, 200);
    assert.equal(r.data.user.emailVerified, true);
    assert.equal(r.data.user.hasPassword, false);
    const login = await call('POST', '/api/auth/login', {
      email: squatted.email,
      password: 'squatter chosen pass',
    });
    assert.equal(login.status, 401);
  });

  test('a Google-only account deletes itself by typing its email', async () => {
    const r = await call('POST', '/api/auth/google', { idToken: tokenFor(squatted) });
    const token = r.data.accessToken;
    const wrong = await call('DELETE', '/api/me', { confirmEmail: 'nobody@x.test' }, token);
    assert.equal(wrong.status, 400);
    const ok = await call('DELETE', '/api/me', { confirmEmail: squatted.email.toUpperCase() }, token);
    assert.equal(ok.status, 200);
  });
});
