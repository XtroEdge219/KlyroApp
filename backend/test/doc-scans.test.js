// Scanned pages kept with a library item: validation, ownership and cascade.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { pool } from '../src/lib/db.js';

const tag = `scans${Date.now()}`;
const password = 'correct horse battery';
let base;
let server;

const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 7)]);

async function call(method, path, body, token) {
  const isBuf = Buffer.isBuffer(body);
  const res = await fetch(base + path, {
    method,
    headers: {
      ...(body !== undefined && !isBuf ? { 'content-type': 'application/json' } : {}),
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: body === undefined ? undefined : isBuf ? body : JSON.stringify(body),
  });
  const type = res.headers.get('content-type') ?? '';
  const data = type.includes('json') ? await res.json() : Buffer.from(await res.arrayBuffer());
  return { status: res.status, data, type };
}

async function signUp(label) {
  const email = `${tag}+${label}@studybuddy.test`;
  const reg = await call('POST', '/api/auth/register', { email, password, name: `User ${label}`, role: 'student' });
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  return { id: ver.data.user.id, token: ver.data.accessToken };
}

before(async () => {
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  await pool.query('DELETE FROM users WHERE email LIKE $1', [`${tag}+%`]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('scanned pages', () => {
  let me;
  let other;
  before(async () => {
    me = await signUp('me');
    other = await signUp('other');
    await call('PUT', '/api/docs/d1', { title: 'Scanned notes', subject: 'Physics', pages: 2, kind: 'image' }, me.token);
  });

  test('needs sign-in and an existing item', async () => {
    assert.equal((await call('PUT', '/api/docs/d1/scans/1', JPEG)).status, 401);
    assert.equal((await call('PUT', '/api/docs/nope/scans/1', JPEG, me.token)).status, 404);
    assert.equal((await call('PUT', '/api/docs/d1/scans/1', JPEG, other.token)).status, 404, 'not someone else’s item');
  });

  test('rejects bad pages, non-images, empty and oversize bodies', async () => {
    assert.equal((await call('PUT', '/api/docs/d1/scans/0', JPEG, me.token)).data.error.code, 'invalid_page');
    assert.equal((await call('PUT', '/api/docs/d1/scans/21', JPEG, me.token)).status, 400);
    assert.equal((await call('PUT', '/api/docs/d1/scans/1', Buffer.from('<svg/>'), me.token)).data.error.code, 'invalid_image');
    assert.equal((await call('PUT', '/api/docs/d1/scans/1', Buffer.alloc(0), me.token)).status, 400);
    const big = Buffer.concat([JPEG, Buffer.alloc(2 * 1024 * 1024)]);
    assert.equal((await call('PUT', '/api/docs/d1/scans/1', big, me.token)).status, 413);
  });

  test('stores, lists and returns pages; replacing keeps one row', async () => {
    assert.equal((await call('PUT', '/api/docs/d1/scans/1', JPEG, me.token)).status, 200);
    assert.equal((await call('PUT', '/api/docs/d1/scans/2', JPEG, me.token)).status, 200);
    assert.equal((await call('PUT', '/api/docs/d1/scans/2', JPEG, me.token)).status, 200);
    const list = await call('GET', '/api/docs/d1/scans', undefined, me.token);
    assert.deepEqual(list.data.pages.map((p) => p.page), [1, 2]);
    const get = await call('GET', '/api/docs/d1/scans/1', undefined, me.token);
    assert.equal(get.type, 'image/jpeg');
    assert.ok(get.data.equals(JPEG));
    assert.equal((await call('GET', '/api/docs/d1/scans/1', undefined, other.token)).status, 404);
  });

  test('updating the item keeps its pages; deleting the item removes them', async () => {
    await call('PUT', '/api/docs/d1', { title: 'Scanned notes v2', subject: 'Physics', pages: 2, kind: 'image' }, me.token);
    assert.equal((await call('GET', '/api/docs/d1/scans', undefined, me.token)).data.pages.length, 2);
    assert.equal((await call('DELETE', '/api/docs/d1/scans', undefined, me.token)).status, 200);
    assert.equal((await call('GET', '/api/docs/d1/scans', undefined, me.token)).data.pages.length, 0);
    await call('PUT', '/api/docs/d1/scans/1', JPEG, me.token);
    await call('DELETE', '/api/docs/d1', undefined, me.token);
    const n = await pool.query('SELECT count(*)::int AS n FROM doc_scans WHERE user_id = $1', [me.id]);
    assert.equal(n.rows[0].n, 0);
  });
});
