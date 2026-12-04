// Admin Students / Teachers pages: role-scoped lists, summaries, search, sorting and per-account learning data.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { resetLimits } from '../src/lib/ratelimit.js';
import { pool } from '../src/lib/db.js';
import { hashPassword } from '../src/lib/security.js';
import { trialKey } from '../src/lib/subscriptions.js';

const tag = `ppl${Date.now()}`;
const password = 'correct horse battery';
let base;
let server;
let token;
const emails = [];

async function call(method, path, body, bearer) {
  const res = await fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', ...(bearer ? { authorization: `Bearer ${bearer}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: res.status, data: await res.json().catch(() => ({})) };
}
const api = (path) => call('GET', `/api/admin${path}`, undefined, token);

async function signUp(label, role) {
  const email = `${tag}+${label}@studybuddy.test`;
  emails.push(email);
  const reg = await call('POST', '/api/auth/register', { email, password, name: `Person ${label}`, role });
  assert.equal(reg.status, 201);
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  assert.equal(ver.status, 200);
  return { email, id: ver.data.user.id };
}

const question = (correct) => ({ id: `q${correct}`, text: 'Q', options: ['a', 'b', 'c'], correct });
let ann, ben, tess;

before(async () => {
  await resetLimits('admin-login:'); // DB-backed limiter: earlier runs would otherwise count against this one
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
  const adminEmail = `${tag}+admin@studybuddy.test`;
  await pool.query('INSERT INTO admins (email, password_hash, name) VALUES ($1, $2, $3)', [adminEmail, await hashPassword(password), 'People admin']);
  token = (await call('POST', '/api/admin/auth/login', { email: adminEmail, password })).data.token;

  ann = await signUp('ann', 'student');
  ben = await signUp('ben', 'student');
  tess = await signUp('tess', 'teacher');

  // Ann: 2 attempts, 100% and 50% → avg 75. Ben: none.
  const attempt = (id, answers) =>
    pool.query(`INSERT INTO quiz_attempts (user_id, id, title, kind, questions, answers) VALUES ($1, $2, 'Set', 'practice', $3, $4)`, [
      ann.id, id, JSON.stringify([question(0), question(1)]), JSON.stringify(answers),
    ]);
  await attempt('a1', [0, 1]);
  await attempt('a2', [0, 2]);
  await pool.query(`INSERT INTO classes (user_id, id, name, subject) VALUES ($1, 'c1', 'Physics 9', 'Physics')`, [tess.id]);
  await pool.query(`INSERT INTO class_members (teacher_id, class_id, student_id) VALUES ($1, 'c1', $2)`, [tess.id, ann.id]);
  await pool.query(`INSERT INTO exams (user_id, id, class_id, title) VALUES ($1, 'e1', 'c1', 'Midterm')`, [tess.id]);
});

after(async () => {
  for (const email of emails) await pool.query('DELETE FROM trial_claims WHERE email_hash = $1', [trialKey(email)]);
  await pool.query('DELETE FROM users WHERE email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admin_audit_log WHERE admin_email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admins WHERE email LIKE $1', [`${tag}+%`]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('students and teachers', () => {
  test('need an admin token', async () => {
    for (const p of ['/students', '/students/summary', '/teachers', '/teachers/summary']) {
      assert.equal((await call('GET', `/api/admin${p}`)).status, 401, p);
    }
  });

  test('student list is role-scoped with scores and search', async () => {
    const res = await api(`/students?q=${tag}&sort=score`);
    assert.equal(res.status, 200);
    assert.deepEqual(res.data.items.map((s) => s.email), [ann.email, ben.email]);
    const [a, b] = res.data.items;
    assert.equal(a.attempts, 2);
    assert.equal(a.avgPercent, 75);
    assert.equal(a.classes, 1);
    assert.equal(b.attempts, 0);
    assert.equal(b.avgPercent, null);
    assert.equal(res.data.total, 2);
    assert.ok(!res.data.items.some((s) => s.email === tess.email), 'teachers are not listed');
  });

  test('teacher list counts classes, students and exams', async () => {
    const res = await api(`/teachers?q=${tag}`);
    assert.equal(res.data.total, 1);
    const [t] = res.data.items;
    assert.equal(t.email, tess.email);
    assert.deepEqual([t.classes, t.students, t.exams, t.lessons], [1, 1, 1, 0]);
  });

  test('summaries are consistent with the lists', async () => {
    const s = await api('/students/summary');
    const list = await api('/students?pageSize=1');
    assert.equal(s.data.total, list.data.total);
    assert.ok(s.data.attempts >= 2 && s.data.inClass >= 1);
    const t = await api('/teachers/summary');
    assert.equal(t.data.total, (await api('/teachers?pageSize=1')).data.total);
    assert.ok(t.data.classes >= 1 && t.data.students >= 1 && t.data.exams >= 1);
  });

  test('status and plan filters narrow the list and ignore unknown values', async () => {
    await pool.query('UPDATE users SET suspended_at = now() WHERE id = $1', [ben.id]);
    const suspended = await api(`/students?q=${tag}&status=suspended`);
    assert.deepEqual(suspended.data.items.map((s) => s.email), [ben.email]);
    assert.equal(suspended.data.items[0].suspended, true);
    const active = await api(`/students?q=${tag}&status=active`);
    assert.deepEqual(active.data.items.map((s) => s.email), [ann.email]);
    assert.equal((await api(`/students?q=${tag}&plan=free`)).data.total, 2, 'new accounts start on Free');
    assert.equal((await api(`/students?q=${tag}&plan=max`)).data.total, 0);
    assert.equal((await api(`/teachers?q=${tag}&status=suspended`)).data.total, 0);
    assert.equal((await api(`/students?q=${tag}&status=nonsense&plan=nonsense`)).data.total, 2, 'unknown filters are ignored');
  });

  test('joined-date range includes both end days and ignores bad dates', async () => {
    const day = new Date().toISOString().slice(0, 10);
    const tomorrow = new Date(Date.now() + 86400000).toISOString().slice(0, 10);
    const yesterday = new Date(Date.now() - 86400000).toISOString().slice(0, 10);
    const count = async (qs) => (await api(`/students?q=${tag}${qs}`)).data.total;
    assert.equal(await count(`&from=${day}&to=${day}`), 2, 'a one-day range holds everyone who joined that day');
    assert.equal(await count(`&from=${tomorrow}`), 0);
    assert.equal(await count(`&to=${yesterday}`), 0);
    assert.equal(await count(`&from=${yesterday}&to=${tomorrow}`), 2);
    assert.equal(await count('&from=2026-02-31&to=nonsense'), 2, 'invalid dates are ignored');
  });

  test('unknown sort falls back instead of failing; paging works', async () => {
    assert.equal((await api('/students?sort=drop-table')).status, 200);
    const page = await api(`/students?q=${tag}&pageSize=1&page=2`);
    assert.equal(page.data.items.length, 1);
  });

  test('user detail carries role-specific learning data', async () => {
    const s = (await api(`/users/${ann.id}`)).data.learning;
    assert.equal(s.kind, 'student');
    assert.equal(s.attempts, 2);
    assert.equal(s.bestPercent, 100);
    assert.equal(s.recent.length, 2);
    assert.equal(s.classes[0].name, 'Physics 9');
    const t = (await api(`/users/${tess.id}`)).data.learning;
    assert.equal(t.kind, 'teacher');
    assert.equal(t.classes[0].students, 1);
    assert.equal(t.exams, 1);
  });
});
