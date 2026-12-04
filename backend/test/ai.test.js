// Built-in AI proxy: validation, auth, rate limit, and that the provider key never leaks.
import assert from 'node:assert/strict';
import { after, afterEach, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { config } from '../src/lib/config.js';
import { pool } from '../src/lib/db.js';
import { resetAiRateLimit } from '../src/lib/ai.js';

const tag = `ai${Date.now()}`;
const password = 'correct horse battery';
let base;
let server;
let token;
const realFetch = globalThis.fetch;
// A provider saved from the admin panel must not leak into these tests.
config.ai.ignoreStored = true;
const realAi = { ...config.ai };
let providerCalls;

const USER = [{ role: 'user', content: 'Hello' }];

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

/** Replaces the provider; every request that is not ours still reaches the real fetch. */
function stubProvider(...replies) {
  providerCalls = [];
  globalThis.fetch = async (url, init) => {
    if (!String(url).startsWith(config.ai.baseUrl)) return realFetch(url, init);
    providerCalls.push({ url: String(url), init, body: JSON.parse(init.body) });
    const r = replies[Math.min(providerCalls.length, replies.length) - 1];
    return new Response(typeof r.body === 'string' ? r.body : JSON.stringify(r.body), {
      status: r.status ?? 200,
      headers: { 'content-type': 'application/json' },
    });
  };
}

const completion = (text) => ({
  body: { choices: [{ message: { role: 'assistant', content: text }, finish_reason: 'stop' }] },
});

before(async () => {
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
  const email = `${tag}@studybuddy.test`;
  const reg = await call('POST', '/api/auth/register', { email, password, name: 'Ai User', role: 'student' });
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  token = ver.data.accessToken;
});

afterEach(async () => {
  globalThis.fetch = realFetch;
  Object.assign(config.ai, realAi);
  await resetAiRateLimit();
});

after(async () => {
  await pool.query('DELETE FROM users WHERE email LIKE $1', [`${tag}%`]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('built-in AI', () => {
  test('needs a signed-in user', async () => {
    config.ai.apiKey = 'sk-secret';
    const r = await call('POST', '/api/ai/chat', { messages: USER });
    assert.equal(r.status, 401);
  });

  test('reports itself unavailable without a provider key', async () => {
    config.ai.apiKey = '';
    const status = await call('GET', '/api/ai/status', undefined, token);
    assert.deepEqual(status.data, { available: false });
    const r = await call('POST', '/api/ai/chat', { messages: USER }, token);
    assert.equal(r.status, 503);
    assert.equal(r.data.error.code, 'ai_unavailable');
  });

  test('forwards with the server key and model, and returns the completion', async () => {
    config.ai.apiKey = 'sk-secret';
    config.ai.model = 'server-model';
    stubProvider(completion('Hi there'));
    const r = await call(
      'POST',
      '/api/ai/chat',
      { messages: USER, temperature: 5, model: 'attacker-model', max_tokens: 999999, json: true },
      token,
    );
    assert.equal(r.status, 200);
    assert.equal(r.data.choices[0].message.content, 'Hi there');
    const sent = providerCalls[0];
    assert.equal(sent.init.headers.authorization, 'Bearer sk-secret');
    assert.equal(sent.body.model, 'server-model');
    assert.equal(sent.body.temperature, 1);
    assert.equal(sent.body.max_tokens, 4096);
    assert.deepEqual(sent.body.response_format, { type: 'json_object' });
  });

  test('retries without response_format when the provider rejects it', async () => {
    config.ai.apiKey = 'sk-secret';
    stubProvider(
      { status: 400, body: { error: { message: 'response_format is not supported' } } },
      completion('{"ok":true}'),
    );
    const r = await call('POST', '/api/ai/chat', { messages: USER, json: true }, token);
    assert.equal(r.status, 200);
    assert.equal(providerCalls.length, 2);
    assert.equal(providerCalls[1].body.response_format, undefined);
  });

  test('accepts inline images and refuses anything else', async () => {
    config.ai.apiKey = 'sk-secret';
    stubProvider(completion('ok'));
    const png = 'data:image/png;base64,iVBORw0KGgo=';
    const okMsg = [
      { role: 'user', content: [{ type: 'text', text: 'read' }, { type: 'image_url', image_url: { url: png } }] },
    ];
    assert.equal((await call('POST', '/api/ai/chat', { messages: okMsg }, token)).status, 200);

    const remote = [
      { role: 'user', content: [{ type: 'image_url', image_url: { url: 'http://169.254.169.254/x' } }] },
    ];
    const bad = [
      { messages: [] },
      { messages: [{ role: 'tool', content: 'x' }] },
      { messages: remote },
      { messages: [{ role: 'user', content: [{ type: 'file', file: 'x' }] }] },
      { messages: [{ role: 'user', content: 'x'.repeat(130_000) }] },
    ];
    for (const body of bad) {
      const r = await call('POST', '/api/ai/chat', body, token);
      assert.equal(r.status, 400, JSON.stringify(r.data));
    }
    assert.equal(providerCalls.length, 1, 'nothing invalid reached the provider');
  });

  test('provider failures never leak the provider message', async () => {
    config.ai.apiKey = 'sk-secret';
    stubProvider({ status: 401, body: { error: { message: 'Incorrect API key sk-secret' } } });
    const r = await call('POST', '/api/ai/chat', { messages: USER }, token);
    assert.equal(r.status, 502);
    assert.equal(r.data.error.code, 'ai_failed');
    assert.ok(!JSON.stringify(r.data).includes('sk-secret'));

    stubProvider({ status: 429, body: {} });
    const busy = await call('POST', '/api/ai/chat', { messages: USER }, token);
    assert.equal(busy.status, 429);
    assert.equal(busy.data.error.code, 'ai_busy');
  });

  test('limits requests per user per minute', async () => {
    config.ai.apiKey = 'sk-secret';
    config.ai.perMinute = 2;
    stubProvider(completion('ok'));
    assert.equal((await call('POST', '/api/ai/chat', { messages: USER }, token)).status, 200);
    assert.equal((await call('POST', '/api/ai/chat', { messages: USER }, token)).status, 200);
    const r = await call('POST', '/api/ai/chat', { messages: USER }, token);
    assert.equal(r.status, 429);
    assert.equal(r.data.error.code, 'rate_limited');
  });

  test('the plan allows a limited number of AI requests per day', async () => {
    config.ai.apiKey = 'sk-secret';
    stubProvider(completion('ok'));
    const { rows } = await pool.query('SELECT id FROM users WHERE email = $1', [`${tag}@studybuddy.test`]);
    const userId = rows[0].id;
    const limit = (await call('GET', '/api/subscription', undefined, token)).data.limits.aiRequestsPerDay;
    assert.equal(limit, 30, 'the Free plan allows 30 a day');

    await pool.query('DELETE FROM ai_usage_events WHERE user_id = $1', [userId]);
    await pool.query(
      `INSERT INTO ai_usage_events (user_id, kind) SELECT $1, 'chat' FROM generate_series(1, $2)`,
      [userId, limit - 1],
    );
    assert.equal((await call('POST', '/api/ai/chat', { messages: USER }, token)).status, 200);
    const over = await call('POST', '/api/ai/chat', { messages: USER }, token);
    assert.equal(over.status, 429);
    assert.equal(over.data.error.code, 'daily_limit');
    assert.equal(providerCalls.length, 1, 'the provider is not called once the allowance is used');

    // Calls older than a day fall out of the window; failed calls never counted.
    await pool.query(`UPDATE ai_usage_events SET created_at = now() - interval '25 hours' WHERE user_id = $1`, [userId]);
    assert.equal((await call('POST', '/api/ai/chat', { messages: USER }, token)).status, 200);
  });
});
