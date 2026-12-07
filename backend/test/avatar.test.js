// Profile pictures: validation, storage, and who may view them.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { pool } from '../src/lib/db.js';

const tag = `avatar${Date.now()}`;
const password = 'correct horse battery';
let base;
let server;

// 1×1 PNG
const PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==',
  'base64',
);

async function call(method, path, body, token, headers = {}) {
  const isBuf = Buffer.isBuffer(body);
  const res = await fetch(base + path, {
    method,
    headers: {
      ...(body !== undefined && !isBuf ? { 'content-type': 'application/json' } : {}),
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...headers,
    },
    body: body === undefined ? undefined : isBuf ? body : JSON.stringify(body),
  });
  const type = res.headers.get('content-type') ?? '';
  const data = type.includes('json') ? await res.json() : Buffer.from(await res.arrayBuffer());
  return { status: res.status, data, type };
}

async function signUp(label, role) {
  const email = `${tag}+${label}@studybuddy.test`;
  const reg = await call('POST', '/api/auth/register', { email, password, name: `User ${label}`, role });
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  return { email, id: ver.data.user.id, token: ver.data.accessToken };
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

describe('profile picture', () => {
  let teacher;
  let student;
  let stranger;
  before(async () => {
    teacher = await signUp('teacher', 'teacher');
    student = await signUp('student', 'student');
    stranger = await signUp('stranger', 'student');
  });

  test('needs sign-in', async () => {
    assert.equal((await call('PUT', '/api/me/avatar', PNG)).status, 401);
    assert.equal((await call('GET', `/api/avatars/${student.id}`)).status, 401);
  });

  test('rejects empty bodies, non-images and oversize files', async () => {
    const hdr = { 'content-type': 'image/png' };
    assert.equal((await call('PUT', '/api/me/avatar', Buffer.alloc(0), student.token, hdr)).status, 400);
    const text = await call('PUT', '/api/me/avatar', Buffer.from('<svg onload=alert(1)>'), student.token, hdr);
    assert.equal(text.status, 400);
    assert.equal(text.data.error.code, 'invalid_image');
    // A GIF is not an accepted format even with an image content-type.
    assert.equal((await call('PUT', '/api/me/avatar', Buffer.from('GIF89a......'), student.token, hdr)).status, 400);
    const big = Buffer.concat([PNG.subarray(0, 8), Buffer.alloc(1024 * 1024 + 10)]);
    assert.equal((await call('PUT', '/api/me/avatar', big, student.token, hdr)).status, 413);
    assert.equal((await call('GET', '/api/me', undefined, student.token)).data.user.avatarUpdatedAt, null);
  });

  test('stores the picture, trusting the bytes rather than the content-type', async () => {
    const put = await call('PUT', '/api/me/avatar', PNG, student.token, { 'content-type': 'text/plain' });
    assert.equal(put.status, 200);
    assert.ok(put.data.avatarUpdatedAt);

    const row = await pool.query('SELECT content_type, data FROM user_avatars WHERE user_id = $1', [student.id]);
    assert.equal(row.rows[0].content_type, 'image/png');
    assert.ok(row.rows[0].data.equals(PNG));

    const me = await call('GET', '/api/me', undefined, student.token);
    assert.equal(me.data.user.avatarUpdatedAt, put.data.avatarUpdatedAt);
    const boot = await call('GET', '/api/bootstrap', undefined, student.token);
    assert.equal(boot.data.user.avatarUpdatedAt, put.data.avatarUpdatedAt);

    const get = await call('GET', `/api/avatars/${student.id}`, undefined, student.token);
    assert.equal(get.status, 200);
    assert.equal(get.type, 'image/png');
    assert.ok(get.data.equals(PNG));
  });

  test('the owner reads their own picture back from /api/me/avatar', async () => {
    assert.equal((await call('GET', '/api/me/avatar')).status, 401);
    const mine = await call('GET', '/api/me/avatar', undefined, student.token);
    assert.equal(mine.status, 200);
    assert.equal(mine.type, 'image/png');
    assert.ok(mine.data.equals(PNG));
    // Someone who never uploaded gets a clean 404, not a server error.
    assert.equal((await call('GET', '/api/me/avatar', undefined, stranger.token)).status, 404);
  });

  test('an unchanged picture revalidates to a 304 via its ETag', async () => {
    const first = await fetch(base + '/api/me/avatar', { headers: { authorization: `Bearer ${student.token}` } });
    const etag = first.headers.get('etag');
    assert.ok(etag);
    assert.match(first.headers.get('cache-control'), /private/);
    await first.arrayBuffer();
    const again = await fetch(base + '/api/me/avatar', {
      headers: { authorization: `Bearer ${student.token}`, 'if-none-match': etag },
    });
    assert.equal(again.status, 304);
  });

  test('replacing keeps a single row and serves the new bytes', async () => {
    const before = (await call('GET', '/api/me', undefined, student.token)).data.user.avatarUpdatedAt;
    const JPEG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0, 16, 0x4a, 0x46, 0x49, 0x46, 0, 1, 1, 0, 0, 1, 0, 1, 0, 0]);
    await new Promise((r) => setTimeout(r, 5));
    assert.equal((await call('PUT', '/api/me/avatar', JPEG, student.token)).status, 200);
    const n = await pool.query('SELECT count(*)::int AS n FROM user_avatars WHERE user_id = $1', [student.id]);
    assert.equal(n.rows[0].n, 1);
    const now = await call('GET', '/api/me/avatar', undefined, student.token);
    assert.equal(now.type, 'image/jpeg');
    assert.ok(now.data.equals(JPEG));
    const after = (await call('GET', '/api/me', undefined, student.token)).data.user.avatarUpdatedAt;
    assert.notEqual(after, before, 'the version marker moves so other devices refetch');
    // Put the PNG back for the class-visibility tests below.
    await call('PUT', '/api/me/avatar', PNG, student.token);
  });

  test('only people who share a class can see it', async () => {
    const url = `/api/avatars/${student.id}`;
    assert.equal((await call('GET', url, undefined, stranger.token)).status, 404);
    assert.equal((await call('GET', url, undefined, teacher.token)).status, 404);

    await call('PUT', '/api/classes/c1', { name: 'Maths', subject: 'Maths' }, teacher.token);
    const code = (await pool.query('SELECT join_code FROM classes WHERE user_id = $1', [teacher.id])).rows[0].join_code;
    assert.equal((await call('POST', '/api/enrollments', { code }, student.token)).status, 201);

    assert.equal((await call('GET', url, undefined, teacher.token)).status, 200);
    assert.equal((await call('GET', url, undefined, stranger.token)).status, 404, 'other students still cannot');

    // And the other direction: the student can see the teacher's picture.
    await call('PUT', '/api/me/avatar', PNG, teacher.token);
    assert.equal((await call('GET', `/api/avatars/${teacher.id}`, undefined, student.token)).status, 200);
    assert.equal((await call('GET', `/api/avatars/${teacher.id}`, undefined, stranger.token)).status, 404);

    const members = await call('GET', '/api/classes/c1/members', undefined, teacher.token);
    assert.ok(members.data.items[0].avatarUpdatedAt, 'members list says who has a picture');
  });

  test('bad ids are 404, removing works, and delete-account removes the row', async () => {
    assert.equal((await call('GET', '/api/avatars/not-a-uuid', undefined, student.token)).status, 404);
    assert.equal((await call('DELETE', '/api/me/avatar', undefined, student.token)).status, 200);
    assert.equal((await call('GET', `/api/avatars/${student.id}`, undefined, student.token)).status, 404);
    assert.equal((await call('GET', '/api/me', undefined, student.token)).data.user.avatarUpdatedAt, null);

    await call('PUT', '/api/me/avatar', PNG, stranger.token);
    await pool.query('DELETE FROM users WHERE id = $1', [stranger.id]);
    const n = await pool.query('SELECT count(*)::int AS n FROM user_avatars WHERE user_id = $1', [stranger.id]);
    assert.equal(n.rows[0].n, 0);
  });
});
