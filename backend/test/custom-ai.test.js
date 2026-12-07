// Custom AI model: only the authorized admin may see, change or use it, and the key never leaks.
import assert from 'node:assert/strict';
import { after, afterEach, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { config } from '../src/lib/config.js';
import { pool } from '../src/lib/db.js';
import { resetAiRateLimit } from '../src/lib/ai.js';
import { resetLimits } from '../src/lib/ratelimit.js';

const tag = `cai${Date.now()}`;
const password = 'correct horse battery';
const CUSTOM_URL = 'https://custom.example.com/v1';
let base;
let server;
let student; // regular account
let admin; // email listed in CUSTOM_AI_EMAILS
let panelAdmin; // email of an admin-panel admin
const realFetch = globalThis.fetch;
config.ai.ignoreStored = true;
const realAi = { ...config.ai, customEmails: [...config.ai.customEmails] };
let calls;

async function call(method, path, body, bearer) {
  const res = await realFetch(base + path, {
    method,
    headers: {
      ...(body !== undefined ? { 'content-type': 'application/json' } : {}),
      ...(bearer ? { authorization: `Bearer ${bearer}` } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: res.status, data: await res.json() };
}

async function signUp(name) {
  const email = `${tag}-${name}@studybuddy.test`;
  const reg = await call('POST', '/api/auth/register', { email, password, name, role: 'student' });
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  return { email, token: ver.data.accessToken };
}

/** Answers every provider call (built-in or custom) and records where it went. */
function stubProviders() {
  calls = [];
  globalThis.fetch = async (url, init) => {
    const u = String(url);
    if (!u.startsWith(config.ai.baseUrl) && !u.startsWith(CUSTOM_URL)) return realFetch(url, init);
    calls.push({ url: u, auth: init.headers.authorization, body: JSON.parse(init.body) });
    return new Response(JSON.stringify({ choices: [{ message: { role: 'assistant', content: 'OK' } }] }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    });
  };
}

const SAVE = { baseUrl: CUSTOM_URL, model: 'my-model', apiKey: 'sk-custom-12345678' };
const USER = [{ role: 'user', content: 'Hello' }];

before(async () => {
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
  student = await signUp('student');
  admin = await signUp('admin');
  panelAdmin = await signUp('paneladmin');
  await pool.query(
    "INSERT INTO admins (email, password_hash, name) VALUES ($1, 'x', 'Panel Admin')",
    [panelAdmin.email],
  );
});

afterEach(async () => {
  globalThis.fetch = realFetch;
  Object.assign(config.ai, realAi, { customEmails: [...realAi.customEmails] });
  await resetAiRateLimit();
  await resetLimits('custom-ai-test:');
});

after(async () => {
  await pool.query('DELETE FROM admins WHERE email LIKE $1', [`${tag}%`]);
  await pool.query('DELETE FROM users WHERE email LIKE $1', [`${tag}%`]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('custom AI access', () => {
  test('regular accounts are refused on every endpoint and see no capability', async () => {
    for (const [method, path, body] of [
      ['GET', '/api/me/custom-ai'],
      ['PUT', '/api/me/custom-ai', SAVE],
      ['DELETE', '/api/me/custom-ai'],
      ['POST', '/api/me/custom-ai/test', SAVE],
    ]) {
      const r = await call(method, path, body, student.token);
      assert.equal(r.status, 403, `${method} ${path}`);
      assert.equal(r.data.error.code, 'forbidden');
    }
    const boot = await call('GET', '/api/bootstrap', undefined, student.token);
    assert.equal(boot.data.capabilities.customAi, false);
    const { rows } = await pool.query(
      'SELECT count(*)::int AS n FROM user_ai_settings s JOIN users u ON u.id = s.user_id WHERE u.email = $1',
      [student.email],
    );
    assert.equal(rows[0].n, 0);
  });

  test('needs sign-in', async () => {
    const r = await call('GET', '/api/me/custom-ai');
    assert.equal(r.status, 401);
  });

  test('the listed admin email can save it; the key is write-only', async () => {
    config.ai.customEmails = [admin.email];
    const me = await call('GET', '/api/me', undefined, admin.token);
    assert.equal(me.data.capabilities.customAi, true);

    const bad = await call('PUT', '/api/me/custom-ai', { ...SAVE, baseUrl: 'http://evil.example.com' }, admin.token);
    assert.equal(bad.status, 400);

    const saved = await call('PUT', '/api/me/custom-ai', SAVE, admin.token);
    assert.equal(saved.status, 200);
    assert.equal(saved.data.enabled, true);
    assert.equal(saved.data.model, 'my-model');
    assert.equal(saved.data.keyHint, '••••5678');
    assert.ok(!JSON.stringify(saved.data).includes('sk-custom'));

    const got = await call('GET', '/api/me/custom-ai', undefined, admin.token);
    assert.equal(got.data.keySet, true);
    assert.ok(!JSON.stringify(got.data).includes('sk-custom'));
    const { rows } = await pool.query(
      'SELECT api_key_enc FROM user_ai_settings s JOIN users u ON u.id = s.user_id WHERE u.email = $1',
      [admin.email],
    );
    assert.ok(!rows[0].api_key_enc.includes('sk-custom'), 'stored encrypted');

    // Changing the model keeps the stored key.
    const again = await call('PUT', '/api/me/custom-ai', { baseUrl: CUSTOM_URL, model: 'other-model' }, admin.token);
    assert.equal(again.status, 200);
    assert.equal(again.data.keySet, true);
  });

  test('chat uses the custom model for the admin, the built-in one for everyone else', async () => {
    config.ai.customEmails = [admin.email];
    config.ai.apiKey = 'sk-builtin';
    config.ai.model = 'server-model';
    await call('PUT', '/api/me/custom-ai', SAVE, admin.token);
    stubProviders();

    const mine = await call('POST', '/api/ai/chat', { messages: USER, model: 'attacker' }, admin.token);
    assert.equal(mine.status, 200);
    assert.ok(calls[0].url.startsWith(CUSTOM_URL));
    assert.equal(calls[0].auth, 'Bearer sk-custom-12345678');
    assert.equal(calls[0].body.model, 'my-model');

    const theirs = await call('POST', '/api/ai/chat', { messages: USER }, student.token);
    assert.equal(theirs.status, 200);
    assert.ok(calls[1].url.startsWith(config.ai.baseUrl));
    assert.equal(calls[1].auth, 'Bearer sk-builtin');
  });

  test('revoking the admin falls back to the built-in model at once', async () => {
    config.ai.customEmails = [admin.email];
    config.ai.apiKey = 'sk-builtin';
    await call('PUT', '/api/me/custom-ai', SAVE, admin.token);
    config.ai.customEmails = [];
    stubProviders();
    const r = await call('POST', '/api/ai/chat', { messages: USER }, admin.token);
    assert.equal(r.status, 200);
    assert.equal(calls[0].auth, 'Bearer sk-builtin');
    assert.equal((await call('GET', '/api/me/custom-ai', undefined, admin.token)).status, 403);
  });

  test('turning it off routes back to the built-in AI; DELETE forgets it', async () => {
    config.ai.customEmails = [admin.email];
    config.ai.apiKey = 'sk-builtin';
    await call('PUT', '/api/me/custom-ai', SAVE, admin.token);
    const off = await call('PUT', '/api/me/custom-ai', { enabled: false }, admin.token);
    assert.equal(off.data.enabled, false);
    stubProviders();
    await call('POST', '/api/ai/chat', { messages: USER }, admin.token);
    assert.equal(calls[0].auth, 'Bearer sk-builtin');
    const del = await call('DELETE', '/api/me/custom-ai', undefined, admin.token);
    assert.equal(del.status, 200);
    const got = await call('GET', '/api/me/custom-ai', undefined, admin.token);
    assert.equal(got.data.keySet, false);
  });

  test('an active admin-panel admin qualifies; a disabled one does not', async () => {
    let me = await call('GET', '/api/me', undefined, panelAdmin.token);
    assert.equal(me.data.capabilities.customAi, true);
    stubProviders();
    const t = await call('POST', '/api/me/custom-ai/test', SAVE, panelAdmin.token);
    assert.equal(t.status, 200);
    assert.equal(t.data.ok, true);
    await pool.query('UPDATE admins SET disabled = true WHERE email = $1', [panelAdmin.email]);
    me = await call('GET', '/api/me', undefined, panelAdmin.token);
    assert.equal(me.data.capabilities.customAi, false);
    assert.equal((await call('GET', '/api/me/custom-ai', undefined, panelAdmin.token)).status, 403);
  });
});
