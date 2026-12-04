// Public legal pages and the crash-report endpoint (both work signed out).
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { pool } from '../src/lib/db.js';

const tag = `legal-${Date.now()}`;
let base;
let server;

const post = (path, body, headers = {}) =>
  fetch(base + path, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...headers },
    body: JSON.stringify(body),
  });

before(async () => {
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  await pool.query('DELETE FROM client_errors WHERE context = $1', [tag]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('legal pages', () => {
  for (const [path, title] of [
    ['/terms', 'Terms of Service'],
    ['/privacy', 'Privacy Policy'],
  ]) {
    test(`${path} is public HTML`, async () => {
      const res = await fetch(base + path);
      assert.equal(res.status, 200);
      assert.match(res.headers.get('content-type'), /text\/html/);
      const html = await res.text();
      assert.ok(html.includes(`<h1>${title}</h1>`));
      assert.ok(html.includes('mailto:'), 'names a contact address');
    });
  }

  test('the policy describes AI processing and account deletion', async () => {
    const html = await (await fetch(base + '/privacy')).text();
    assert.match(html, /AI provider/);
    assert.match(html, /delete your account/i);
  });
});

describe('crash reports', () => {
  test('a report is stored without signing in', async () => {
    const res = await post('/api/client-errors', {
      message: 'Null check operator used on a null value',
      stack: '#0 main',
      platform: 'ios',
      appVersion: '1.0.0+1',
      context: tag,
    });
    assert.equal(res.status, 201);
    const { rows } = await pool.query('SELECT * FROM client_errors WHERE context = $1', [tag]);
    assert.equal(rows.length, 1);
    assert.equal(rows[0].platform, 'ios');
    assert.equal(rows[0].user_id, null);
  });

  test('fields are clamped and a message is required', async () => {
    const long = await post('/api/client-errors', { message: 'x'.repeat(5000), context: tag });
    assert.equal(long.status, 201);
    const { rows } = await pool.query(
      'SELECT length(message) AS n FROM client_errors WHERE context = $1 ORDER BY created_at DESC LIMIT 1',
      [tag],
    );
    assert.equal(rows[0].n, 1000);
    assert.equal((await post('/api/client-errors', { stack: 'only a stack' })).status, 400);
    assert.equal((await post('/api/client-errors', {})).status, 400);
  });

  test('an invalid token is ignored rather than rejected', async () => {
    const res = await post('/api/client-errors', { message: 'boom', context: tag }, { authorization: 'Bearer nope' });
    assert.equal(res.status, 201);
  });
});
