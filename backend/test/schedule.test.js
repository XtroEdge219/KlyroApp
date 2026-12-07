// Study calendar (`schedule` resource): validation, ownership, role scope and bootstrap.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { pool } from '../src/lib/db.js';

const tag = `sch${Date.now()}`;
const password = 'correct horse battery';
let base;
let server;
let student;
let other;
let teacher;

async function call(method, path, body, bearer) {
  const res = await fetch(base + path, {
    method,
    headers: {
      ...(body !== undefined ? { 'content-type': 'application/json' } : {}),
      ...(bearer ? { authorization: `Bearer ${bearer}` } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: res.status, data: await res.json() };
}

async function signUp(name, role) {
  const email = `${tag}-${name}@studybuddy.test`;
  const reg = await call('POST', '/api/auth/register', { email, password, name, role });
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  return ver.data.accessToken;
}

const SESSION = {
  subject: 'Physics',
  title: 'Kinematics review',
  startDate: '2026-12-08',
  startTime: '17:30',
  durationMinutes: 45,
  repeat: 'weekly',
  weekdays: [2, 4],
  untilDate: '2027-02-01',
  reminderMinutes: 15,
  overrides: { '2026-12-10': { status: 'completed', at: '2026-12-10T18:15:00Z' } },
};

before(async () => {
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
  student = await signUp('student', 'student');
  other = await signUp('other', 'student');
  teacher = await signUp('teacher', 'teacher');
});

after(async () => {
  await pool.query('DELETE FROM users WHERE email LIKE $1', [`${tag}%`]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('study schedule', () => {
  test('saves a recurring session and returns it in the list and bootstrap', async () => {
    const put = await call('PUT', '/api/schedule/ses-1', SESSION, student);
    assert.equal(put.status, 200);
    assert.equal(put.data.repeat, 'weekly');
    assert.deepEqual(put.data.weekdays, [2, 4]);
    assert.equal(put.data.overrides['2026-12-10'].status, 'completed');
    assert.ok(put.data.createdAt);

    const list = await call('GET', '/api/schedule', undefined, student);
    assert.deepEqual(list.data.items.map((s) => s.id), ['ses-1']);
    const boot = await call('GET', '/api/bootstrap', undefined, student);
    assert.equal(boot.data.schedule.length, 1);
    assert.equal(boot.data.schedule[0].reminderMinutes, 15);
  });

  test('an update (reschedule one, skip another) keeps the same row', async () => {
    const put = await call('PUT', '/api/schedule/ses-1', {
      ...SESSION,
      overrides: { ...SESSION.overrides, '2026-12-15': { date: '2026-12-16', time: '08:00' }, '2026-12-17': { status: 'skipped' } },
    }, student);
    assert.equal(put.status, 200);
    assert.equal(put.data.overrides['2026-12-15'].time, '08:00');
    const list = await call('GET', '/api/schedule', undefined, student);
    assert.equal(list.data.items.length, 1);
  });

  test('rejects malformed dates, times, durations, weekdays and overrides', async () => {
    for (const patch of [
      { startDate: '08/12/2026' },
      { startTime: '25:00' },
      { startTime: '7:5' },
      { durationMinutes: 2 },
      { repeat: 'hourly' },
      { weekdays: [0, 8] },
      { untilDate: 'soon' },
      { reminderMinutes: 5000 },
      { overrides: { tomorrow: { status: 'completed' } } },
      { overrides: { '2026-12-10': { status: 'done' } } },
      { overrides: [] },
      { subject: '' },
    ]) {
      const r = await call('PUT', '/api/schedule/ses-bad', { ...SESSION, ...patch }, student);
      assert.equal(r.status, 400, JSON.stringify(patch));
    }
  });

  test('a one-off session with no reminder is allowed', async () => {
    const r = await call('PUT', '/api/schedule/ses-2', {
      subject: 'Maths', startDate: '2026-12-09', startTime: '09:00', reminderMinutes: null,
    }, student);
    assert.equal(r.status, 200);
    assert.equal(r.data.repeat, 'none');
    assert.equal(r.data.reminderMinutes, null);
    assert.equal(r.data.durationMinutes, 60);
  });

  test('other students never see or delete it; teachers are refused', async () => {
    const theirs = await call('GET', '/api/schedule', undefined, other);
    assert.equal(theirs.data.items.length, 0);
    const del = await call('DELETE', '/api/schedule/ses-1', undefined, other);
    assert.equal(del.status, 404);
    const t = await call('PUT', '/api/schedule/ses-t', SESSION, teacher);
    assert.equal(t.status, 403);
    const boot = await call('GET', '/api/bootstrap', undefined, teacher);
    assert.deepEqual(boot.data.schedule, []);
  });

  test('delete removes the series', async () => {
    const del = await call('DELETE', '/api/schedule/ses-1', undefined, student);
    assert.equal(del.status, 200);
    const list = await call('GET', '/api/schedule', undefined, student);
    assert.deepEqual(list.data.items.map((s) => s.id), ['ses-2']);
  });
});
