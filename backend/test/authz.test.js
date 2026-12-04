// Authorization: roles, class enrolment, sessions and lockout. Creates throwaway
// accounts (tagged below) and removes them afterwards.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { pool } from '../src/lib/db.js';

const tag = `authz${Date.now()}`;
const password = 'correct horse battery';
let base;
let server;

async function call(method, path, body, token, headers = {}) {
  const res = await fetch(base + path, {
    method,
    headers: {
      'content-type': 'application/json',
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...headers,
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({}));
  return { status: res.status, data };
}

async function signUp(label, role) {
  const email = `${tag}+${label}@studybuddy.test`;
  const reg = await call('POST', '/api/auth/register', { email, password, name: `User ${label}`, role });
  assert.equal(reg.status, 201);
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  assert.equal(ver.status, 200);
  return { email, ...ver.data, token: ver.data.accessToken };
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

describe('roles', () => {
  let student;
  let teacher;
  before(async () => {
    student = await signUp('role-student', 'student');
    teacher = await signUp('role-teacher', 'teacher');
  });

  test('students are refused teacher collections', async () => {
    for (const name of ['classes', 'lessons', 'exams']) {
      const list = await call('GET', `/api/${name}`, undefined, student.token);
      assert.equal(list.status, 403, name);
      assert.equal(list.data.error.code, 'forbidden');
      assert.equal((await call('PUT', `/api/${name}/x1`, { name: 'x', title: 'x' }, student.token)).status, 403);
      assert.equal((await call('DELETE', `/api/${name}/x1`, undefined, student.token)).status, 403);
    }
    const ok = await call('PUT', '/api/classes/c1', { name: 'Physics' }, teacher.token);
    assert.equal(ok.status, 200);
  });

  test('teachers are refused student-only enrolment routes', async () => {
    assert.equal((await call('GET', '/api/enrollments', undefined, teacher.token)).status, 403);
    assert.equal((await call('POST', '/api/enrollments', { code: 'ABCDEFGH' }, teacher.token)).status, 403);
  });

  test('students are refused teacher-only class routes', async () => {
    assert.equal((await call('GET', '/api/classes/c1/members', undefined, student.token)).status, 403);
    assert.equal((await call('POST', '/api/classes/c1/regenerate-code', {}, student.token)).status, 403);
  });

  test('bootstrap only carries what the role can use', async () => {
    const s = await call('GET', '/api/bootstrap', undefined, student.token);
    assert.deepEqual(s.data.classes, []);
    assert.deepEqual(s.data.enrollments, []);
    const t = await call('GET', '/api/bootstrap', undefined, teacher.token);
    assert.equal(t.data.classes.length, 1);
  });

  test('the account type is fixed at sign-up', async () => {
    const up = await call('PATCH', '/api/me', { role: 'teacher' }, student.token);
    assert.equal(up.status, 403);
    assert.equal(up.data.error.code, 'role_locked');
    assert.equal((await call('GET', '/api/classes', undefined, student.token)).status, 403);
    // Re-sending the current role (the app does this with every profile save) is fine.
    assert.equal((await call('PATCH', '/api/me', { role: 'student', name: 'Renamed' }, student.token)).status, 200);
  });

  test('tokens without a session id are rejected', async () => {
    const jwt = (await import('jsonwebtoken')).default;
    const { config } = await import('../src/lib/config.js');
    const legacy = jwt.sign({ typ: 'access' }, config.jwtSecret, { subject: student.user.id, expiresIn: 60 });
    assert.equal((await call('GET', '/api/me', undefined, legacy)).status, 401);
  });
});

describe('class enrolment', () => {
  let teacher;
  let other;
  let ann;
  let ben;
  let code;

  before(async () => {
    teacher = await signUp('enrol-teacher', 'teacher');
    other = await signUp('enrol-other', 'teacher');
    ann = await signUp('enrol-ann', 'student');
    ben = await signUp('enrol-ben', 'student');
  });

  test('every class gets a unique server-generated join code', async () => {
    const put = await call('PUT', '/api/classes/c1', { name: 'Physics 11A', subject: 'Physics', joinCode: 'HACKED22' }, teacher.token);
    assert.equal(put.status, 200);
    assert.match(put.data.joinCode, /^[A-HJ-NP-Z2-9]{8}$/);
    assert.notEqual(put.data.joinCode, 'HACKED22');
    code = put.data.joinCode;

    const again = await call('PUT', '/api/classes/c1', { name: 'Physics 11A (renamed)' }, teacher.token);
    assert.equal(again.data.joinCode, code, 'saving again keeps the code');

    const second = await call('PUT', '/api/classes/c2', { name: 'Maths' }, teacher.token);
    assert.notEqual(second.data.joinCode, code);
  });

  test('a student joins with the code (case and dashes ignored), and joining twice is harmless', async () => {
    const typed = `${code.slice(0, 4)}-${code.slice(4)}`.toLowerCase();
    const r = await call('POST', '/api/enrollments', { code: typed }, ann.token);
    assert.equal(r.status, 201);
    assert.equal(r.data.name, 'Physics 11A (renamed)');
    assert.equal(r.data.teacherName, 'User enrol-teacher');
    assert.equal((await call('POST', '/api/enrollments', { code }, ann.token)).status, 201);
    const list = await call('GET', '/api/enrollments', undefined, ann.token);
    assert.equal(list.data.items.length, 1);
    const boot = await call('GET', '/api/bootstrap', undefined, ann.token);
    assert.equal(boot.data.enrollments[0].code, code);
  });

  test('bad or unknown codes are refused', async () => {
    assert.equal((await call('POST', '/api/enrollments', { code: 'nope' }, ben.token)).status, 400);
    const none = await call('POST', '/api/enrollments', { code: 'ZZZZZZZZ' }, ben.token);
    assert.equal(none.status, 404);
    assert.equal(none.data.error.code, 'class_not_found');
  });

  test('the owning teacher sees members; other teachers cannot', async () => {
    await call('POST', '/api/enrollments', { code }, ben.token);
    const mine = await call('GET', '/api/classes/c1/members', undefined, teacher.token);
    assert.deepEqual(mine.data.items.map((m) => m.name), ['User enrol-ann', 'User enrol-ben']);
    assert.equal(mine.data.items[0].email, ann.email);
    assert.equal((await call('GET', '/api/classes/c1/members', undefined, other.token)).status, 404);
    assert.equal((await call('GET', '/api/classes/nope/members', undefined, teacher.token)).status, 404);
    const annId = mine.data.items[0].id;
    assert.equal((await call('DELETE', `/api/classes/c1/members/${annId}`, undefined, other.token)).status, 404);
  });

  test("one teacher's class list never contains another's classes", async () => {
    assert.deepEqual((await call('GET', '/api/classes', undefined, other.token)).data.items, []);
    assert.equal((await call('DELETE', '/api/classes/c1', undefined, other.token)).status, 404);
  });

  test('regenerating the code invalidates the old one but keeps members', async () => {
    const r = await call('POST', '/api/classes/c1/regenerate-code', {}, teacher.token);
    assert.equal(r.status, 200);
    assert.notEqual(r.data.joinCode, code);
    const late = await signUp('enrol-late', 'student');
    assert.equal((await call('POST', '/api/enrollments', { code }, late.token)).status, 404);
    assert.equal((await call('POST', '/api/enrollments', { code: r.data.joinCode }, late.token)).status, 201);
    assert.equal((await call('GET', '/api/enrollments', undefined, ann.token)).data.items.length, 1);
    assert.equal((await call('POST', '/api/classes/c1/regenerate-code', {}, other.token)).status, 404);
    code = r.data.joinCode;
  });

  test('a student can leave; a teacher can remove a student', async () => {
    assert.equal((await call('DELETE', `/api/enrollments/${code}`, undefined, ann.token)).status, 200);
    assert.equal((await call('DELETE', `/api/enrollments/${code}`, undefined, ann.token)).status, 404);
    const members = await call('GET', '/api/classes/c1/members', undefined, teacher.token);
    const benRow = members.data.items.find((m) => m.name === 'User enrol-ben');
    assert.equal((await call('DELETE', `/api/classes/c1/members/${benRow.id}`, undefined, teacher.token)).status, 200);
    assert.equal((await call('GET', '/api/enrollments', undefined, ben.token)).data.items.length, 0);
  });

  test('deleting a class drops its enrolments', async () => {
    await call('POST', '/api/enrollments', { code }, ann.token);
    assert.equal((await call('GET', '/api/enrollments', undefined, ann.token)).data.items.length, 1);
    assert.equal((await call('DELETE', '/api/classes/c1', undefined, teacher.token)).status, 200);
    assert.equal((await call('GET', '/api/enrollments', undefined, ann.token)).data.items.length, 0);
  });
});

describe('sessions', () => {
  let phone;
  let laptop;
  const email = `${tag}+sessions@studybuddy.test`;

  before(async () => {
    phone = await signUp('sessions', 'student');
    const login = await call('POST', '/api/auth/login', { email, password }, null, {
      'user-agent': 'Mozilla/5.0 (Windows NT 10.0) Chrome/120 Safari/537.36',
    });
    assert.equal(login.status, 200);
    laptop = login.data;
  });

  test('lists devices and flags the current one', async () => {
    const r = await call('GET', '/api/me/sessions', undefined, phone.token);
    assert.equal(r.data.items.length, 2);
    assert.equal(r.data.items.filter((s) => s.current).length, 1);
    assert.ok(r.data.items.some((s) => s.device === 'Chrome on Windows'));
  });

  test('refreshing keeps the same session', async () => {
    const ids = async () =>
      (await call('GET', '/api/me/sessions', undefined, laptop.accessToken)).data.items.map((s) => s.id).sort();
    const before = await ids();
    const rot = await call('POST', '/api/auth/refresh', { refreshToken: laptop.refreshToken }, null);
    assert.equal(rot.status, 200);
    laptop = rot.data;
    assert.deepEqual(await ids(), before);
  });

  test('revoking a device signs it out immediately, and only your own devices can be revoked', async () => {
    const list = await call('GET', '/api/me/sessions', undefined, phone.token);
    const laptopId = list.data.items.find((s) => !s.current).id;
    assert.equal((await call('GET', '/api/me', undefined, laptop.accessToken)).status, 200);

    const stranger = await signUp('sessions-stranger', 'student');
    assert.equal((await call('DELETE', `/api/me/sessions/${laptopId}`, undefined, stranger.token)).status, 404);

    assert.equal((await call('DELETE', `/api/me/sessions/${laptopId}`, undefined, phone.token)).status, 200);
    const gone = await call('GET', '/api/me', undefined, laptop.accessToken);
    assert.equal(gone.status, 401);
    assert.equal(gone.data.error.code, 'session_revoked');
    assert.equal((await call('POST', '/api/auth/refresh', { refreshToken: laptop.refreshToken }, null)).status, 401);
    assert.equal((await call('GET', '/api/me', undefined, phone.token)).status, 200);
  });

  test('sign out everywhere else keeps this device; password change does too', async () => {
    const second = (await call('POST', '/api/auth/login', { email, password }, null)).data;
    assert.equal((await call('POST', '/api/me/sessions/revoke-others', {}, phone.token)).status, 200);
    assert.equal((await call('GET', '/api/me', undefined, second.accessToken)).status, 401);
    assert.equal((await call('GET', '/api/me', undefined, phone.token)).status, 200);

    const third = (await call('POST', '/api/auth/login', { email, password }, null)).data;
    const change = await call(
      'POST',
      '/api/me/password',
      { currentPassword: password, newPassword: 'a different one 9' },
      phone.token,
    );
    assert.equal(change.status, 200);
    assert.equal((await call('GET', '/api/me', undefined, third.accessToken)).status, 401);
    assert.equal((await call('GET', '/api/me', undefined, phone.token)).status, 200);
  });

  test('logout ends the session for its access token too', async () => {
    const login = (await call('POST', '/api/auth/login', { email, password: 'a different one 9' }, null)).data;
    await call('POST', '/api/auth/logout', { refreshToken: login.refreshToken }, null);
    assert.equal((await call('GET', '/api/me', undefined, login.accessToken)).status, 401);
  });
});

describe('lockout', () => {
  const wrong = { password: 'wrong password!' };

  test('repeated wrong passwords lock the account, even for the right password, until reset', async () => {
    const victim = await signUp('lockout', 'student');
    for (let i = 0; i < 8; i++) {
      const r = await call('POST', '/api/auth/login', { email: victim.email, ...wrong }, null);
      assert.equal(r.status, 401);
    }
    const locked = await call('POST', '/api/auth/login', { email: victim.email, password }, null);
    assert.equal(locked.status, 429);
    assert.equal(locked.data.error.code, 'account_locked');

    // Resetting the password through email clears the lock.
    const f = await call('POST', '/api/auth/forgot', { email: victim.email }, null);
    const v = await call('POST', '/api/auth/verify-reset', { email: victim.email, code: f.data.devCode }, null);
    const reset = await call('POST', '/api/auth/reset', { resetToken: v.data.resetToken, password: 'fresh start 4567' }, null);
    assert.equal(reset.status, 200);
    const again = await call('POST', '/api/auth/login', { email: victim.email, password: 'fresh start 4567' }, null);
    assert.equal(again.status, 200);
  });

  test('a successful login resets the counter', async () => {
    const user = await signUp('lockout-reset', 'student');
    const miss = (n) =>
      Promise.all(Array.from({ length: n }, () => call('POST', '/api/auth/login', { email: user.email, ...wrong }, null)));
    await miss(5);
    assert.equal((await call('POST', '/api/auth/login', { email: user.email, password }, null)).status, 200);
    await miss(5);
    assert.equal((await call('POST', '/api/auth/login', { email: user.email, password }, null)).status, 200);
  });
});
