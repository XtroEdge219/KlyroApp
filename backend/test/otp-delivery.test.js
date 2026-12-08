// Sign-up / reset codes: the resend cooldown must not block a repeated "Create account" tap, and a
// server that can't send email must say so before anything is saved (no database: a fake pool).
// Run alone: node --test test/otp-delivery.test.js
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { beforeEach, test } from 'node:test';
import { fileURLToPath } from 'node:url';

process.env.JWT_SECRET ??= 'test-secret-that-is-at-least-32-characters-long';
process.env.SMTP_HOST = '';

// otp_codes rows for one user; `age` is seconds since the code was created.
let codes;
let statements;
globalThis.__studybuddyPool = {
  async query(text) {
    statements.push(text.trim().split(/\s+/)[0]);
    if (text.includes('SELECT extract(epoch')) {
      const row = codes.at(-1);
      return { rows: row ? [{ age: row.age, usable: row.attempts < 5 }] : [] };
    }
    if (text.startsWith('DELETE FROM otp_codes')) codes = [];
    if (text.includes('INSERT INTO otp_codes')) codes.push({ age: 0, attempts: 0 });
    return { rows: [], rowCount: 0 };
  },
};

const { deliverCode } = await import('../src/lib/authFlow.js');
const { createOtp } = await import('../src/lib/security.js');
const user = { id: '00000000-0000-0000-0000-000000000001', email: 'student@studybuddy.test' };

beforeEach(() => {
  codes = [];
  statements = [];
});

test('first request creates and returns a code', async () => {
  const out = await deliverCode(user, 'verify_email', { reuseRecent: true });
  assert.match(out.devCode, /^\d{6}$/);
  assert.equal(codes.length, 1);
});

test('a repeated sign-up within the cooldown keeps the code already sent', async () => {
  codes = [{ age: 21, attempts: 0 }];
  const out = await deliverCode(user, 'verify_email', { reuseRecent: true });
  assert.deepEqual(out, { alreadySent: true });
  assert.deepEqual(codes, [{ age: 21, attempts: 0 }]);
  assert.ok(!statements.includes('INSERT'));
});

test('an explicit resend within the cooldown still waits', async () => {
  codes = [{ age: 21, attempts: 0 }];
  await assert.rejects(createOtp(user.id, 'verify_email'), (e) => {
    assert.equal(e.status, 429);
    assert.match(e.message, /wait 9s/);
    return true;
  });
});

test('a used-up recent code is replaced only after the cooldown', async () => {
  codes = [{ age: 5, attempts: 5 }];
  await assert.rejects(createOtp(user.id, 'verify_email', { reuseRecent: true }), { status: 429 });
  codes = [{ age: 31, attempts: 5 }];
  assert.match(await createOtp(user.id, 'verify_email', { reuseRecent: true }), /^\d{6}$/);
});

test('production without SMTP refuses before creating a code', () => {
  const backend = fileURLToPath(new URL('..', import.meta.url));
  const script = `
    globalThis.__studybuddyPool = { query() { throw new Error('touched the database'); } };
    const { deliverCode } = await import('./src/lib/authFlow.js');
    try { await deliverCode({ id: 'u', email: 'a@b.c' }, 'verify_email'); console.log('sent'); }
    catch (e) { console.log(JSON.stringify({ status: e.status, code: e.code, message: e.message })); }`;
  const run = spawnSync(process.execPath, ['--input-type=module', '-e', script], {
    cwd: backend,
    env: { ...process.env, NODE_ENV: 'production', SMTP_HOST: '' },
    encoding: 'utf8',
  });
  const out = JSON.parse(run.stdout.trim().split('\n').at(-1));
  assert.equal(out.status, 503);
  assert.equal(out.code, 'mail_unavailable');
  assert.doesNotMatch(out.message, /not configured/);
});
