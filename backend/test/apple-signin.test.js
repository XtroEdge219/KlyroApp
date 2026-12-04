// Sign in with Apple against the configured database. Apple's published keys are replaced
// by a locally generated pair, so the real signature / issuer / audience / nonce checks run.
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { after, before, describe, test } from 'node:test';
import jwt from 'jsonwebtoken';

process.env.SMTP_HOST = '';
const { createApp } = await import('./helpers/app.mjs');
const { config } = await import('../src/lib/config.js');
const { pool } = await import('../src/lib/db.js');
const { nonceHash } = await import('../src/lib/appleSignIn.js');

const stamp = Date.now();
const newcomer = { sub: `a-new-${stamp}`, email: `a.new+${stamp}@studybuddy.test` };
const existing = { sub: `a-old-${stamp}`, email: `a.old+${stamp}@studybuddy.test` };
const emails = [newcomer.email, existing.email];
const realFetch = globalThis.fetch;
const { publicKey, privateKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
const KID = 'test-key';
let base;
let server;

globalThis.fetch = async (url, init) =>
  String(url).startsWith('https://appleid.apple.com/auth/keys')
    ? new Response(JSON.stringify({ keys: [{ ...publicKey.export({ format: 'jwk' }), kid: KID, alg: 'RS256', use: 'sig' }] }))
    : realFetch(url, init);

const nonce = () => crypto.randomBytes(12).toString('hex');

function tokenFor(id, { raw = nonce(), aud = config.apple.signInAudiences[0], iss = 'https://appleid.apple.com', ...claims } = {}) {
  const body = { email: id.email, email_verified: 'true', nonce: nonceHash(raw), ...claims };
  const token = jwt.sign(body, privateKey, {
    algorithm: 'RS256',
    keyid: KID,
    subject: id.sub,
    audience: aud,
    issuer: iss,
    expiresIn: 600,
  });
  return { identityToken: token, nonce: raw };
}

async function call(path, body) {
  const res = await realFetch(base + path, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  });
  return { status: res.status, data: await res.json().catch(() => ({})) };
}

before(async () => {
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  globalThis.fetch = realFetch;
  await pool.query('DELETE FROM users WHERE lower(email) = ANY($1)', [emails]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('POST /api/auth/apple', () => {
  test('rejects tokens Apple did not sign for this app', async () => {
    const bad = [
      { ...tokenFor(newcomer, { aud: 'com.someone.else' }) },
      { ...tokenFor(newcomer, { iss: 'https://evil.example' }) },
      { identityToken: 'x'.repeat(60), nonce: nonce() },
    ];
    for (const b of bad) {
      const r = await call('/api/auth/apple', b);
      assert.equal(r.status, 401, JSON.stringify(r.data));
      assert.equal(r.data.error.code, 'apple_invalid_token');
    }
    assert.equal((await call('/api/auth/apple', {})).status, 400);
  });

  test('a replayed token with a different nonce is refused', async () => {
    const t = tokenFor(newcomer);
    const r = await call('/api/auth/apple', { identityToken: t.identityToken, nonce: nonce() });
    assert.equal(r.status, 401);
    assert.equal(r.data.error.code, 'apple_invalid_token');
  });

  test('an unverified email is refused', async () => {
    const r = await call('/api/auth/apple', tokenFor(newcomer, { email_verified: 'false' }));
    assert.equal(r.status, 401);
    assert.equal(r.data.error.code, 'apple_unverified');
  });

  test('a new address is asked for a role, then the account is created', async () => {
    const t = tokenFor(newcomer);
    const ask = await call('/api/auth/apple', { ...t, name: 'Nadia Khan' });
    assert.equal(ask.status, 409);
    assert.equal(ask.data.error.code, 'role_required');
    assert.equal(ask.data.email, newcomer.email);
    assert.equal(ask.data.name, 'Nadia Khan');
    assert.equal((await pool.query('SELECT 1 FROM users WHERE lower(email) = $1', [newcomer.email])).rowCount, 0);

    const made = await call('/api/auth/apple', { ...t, name: 'Nadia Khan', role: 'teacher' });
    assert.equal(made.status, 200, JSON.stringify(made.data));
    assert.equal(made.data.user.role, 'teacher');
    assert.equal(made.data.user.name, 'Nadia Khan');
    assert.equal(made.data.user.emailVerified, true);
    assert.equal(made.data.user.appleLinked, true);
    assert.ok(made.data.accessToken);
  });

  test('a returning user signs in by Apple id, even without an email in the token', async () => {
    const r = await call('/api/auth/apple', tokenFor(newcomer, { email: undefined, email_verified: undefined }));
    assert.equal(r.status, 200, JSON.stringify(r.data));
    assert.equal(r.data.user.email, newcomer.email);
  });

  test('a verified email links an existing account and drops an unverified password', async () => {
    const reg = await call('/api/auth/register', {
      email: existing.email,
      password: 'correct horse battery',
      name: 'Old Name',
      role: 'student',
    });
    assert.equal(reg.status, 201, JSON.stringify(reg.data));
    const r = await call('/api/auth/apple', tokenFor(existing));
    assert.equal(r.status, 200, JSON.stringify(r.data));
    assert.equal(r.data.user.name, 'Old Name');
    assert.equal(r.data.user.appleLinked, true);
    assert.equal(r.data.user.hasPassword, false, 'a password set before the email was verified is dropped');
  });

  test('an email linked to another Apple account is not taken over', async () => {
    const r = await call('/api/auth/apple', tokenFor({ sub: `a-other-${stamp}`, email: existing.email }));
    assert.equal(r.status, 409);
    assert.equal(r.data.error.code, 'apple_conflict');
  });

  test('a first sign-in with no email at all cannot create an account', async () => {
    const r = await call('/api/auth/apple', tokenFor({ sub: `a-none-${stamp}` }, { email: undefined, email_verified: undefined, role: 'student' }));
    assert.equal(r.status, 401);
  });
});
