// End-to-end test against the configured database. It creates one throwaway
// account and deletes it (cascading to all of its data) when finished.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { pool } from '../src/lib/db.js';

const email = `test+${Date.now()}@studybuddy.test`;
const password = 'correct horse battery';
let base;
let server;
let tokens;

async function call(method, path, body, token = tokens?.accessToken) {
  const res = await fetch(base + path, {
    method,
    headers: {
      'content-type': 'application/json',
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({}));
  return { status: res.status, data };
}

before(async () => {
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  await pool.query('DELETE FROM users WHERE lower(email) = $1', [email]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

describe('auth', () => {
  let devCode;

  test('health check reaches the database', async () => {
    const r = await call('GET', '/health');
    assert.equal(r.status, 200);
  });

  test('protected routes reject anonymous callers', async () => {
    assert.equal((await call('GET', '/api/me')).status, 401);
    assert.equal((await call('GET', '/api/docs')).status, 401);
  });

  test('register validates input', async () => {
    const bad = await call('POST', '/api/auth/register', { email: 'nope', password, name: 'T' });
    assert.equal(bad.status, 400);
    const weak = await call('POST', '/api/auth/register', { email, password: 'short', name: 'T' });
    assert.equal(weak.status, 400);
  });

  test('register sends a code and login is blocked until verified', async () => {
    const r = await call('POST', '/api/auth/register', {
      email,
      password,
      name: 'Test Teacher',
      role: 'teacher',
    });
    assert.equal(r.status, 201);
    assert.match(r.data.devCode, /^\d{6}$/);
    devCode = r.data.devCode;

    const login = await call('POST', '/api/auth/login', { email, password });
    assert.equal(login.status, 403);
    assert.equal(login.data.error.code, 'email_not_verified');
    // The failed login issued a fresh code only if the cooldown allowed it.
  });

  test('wrong code is rejected, right code signs in', async () => {
    const wrong = await call('POST', '/api/auth/verify-email', {
      email,
      code: devCode === '000000' ? '111111' : '000000',
    });
    assert.equal(wrong.status, 400);

    const ok = await call('POST', '/api/auth/verify-email', { email, code: devCode });
    assert.equal(ok.status, 200);
    assert.equal(ok.data.user.email, email);
    assert.equal(ok.data.user.emailVerified, true);
    assert.ok(ok.data.accessToken && ok.data.refreshToken);
    tokens = ok.data;
  });

  test('duplicate registration is refused once verified', async () => {
    const r = await call('POST', '/api/auth/register', { email, password, name: 'Again' });
    assert.equal(r.status, 409);
  });

  test('login checks the password', async () => {
    const bad = await call('POST', '/api/auth/login', { email, password: 'wrong password!' });
    assert.equal(bad.status, 401);
    const ok = await call('POST', '/api/auth/login', { email, password });
    assert.equal(ok.status, 200);
  });

  test('refresh rotates tokens and the old one stops working', async () => {
    const old = tokens.refreshToken;
    const r = await call('POST', '/api/auth/refresh', { refreshToken: old }, null);
    assert.equal(r.status, 200);
    assert.notEqual(r.data.refreshToken, old);
    tokens = r.data;
    const replay = await call('POST', '/api/auth/refresh', { refreshToken: old }, null);
    assert.equal(replay.status, 401);
  });
});

describe('profile', () => {
  test('PATCH /me updates profile and merges settings', async () => {
    const a = await call('PATCH', '/api/me', {
      affiliation: 'Undergraduate · Year 2',
      subjects: ['Physics', 'Mathematics'],
      studyGoal: 'Exam preparation',
      settings: { haptics: false, appearance: 'dark' },
    });
    assert.equal(a.status, 200);
    const b = await call('PATCH', '/api/me', { settings: { studyReminders: false } });
    assert.deepEqual(b.data.user.settings, {
      haptics: false,
      appearance: 'dark',
      studyReminders: false,
    });
    assert.deepEqual(b.data.user.subjects, ['Physics', 'Mathematics']);
  });

  test('daily study target is saved and validated', async () => {
    const ok = await call('PATCH', '/api/me', { dailyGoalMinutes: 45 });
    assert.equal(ok.status, 200);
    assert.equal(ok.data.user.dailyGoalMinutes, 45);
    for (const bad of [-1, 721, 12.5, '30']) {
      const r = await call('PATCH', '/api/me', { dailyGoalMinutes: bad });
      assert.equal(r.status, 400, `rejects ${JSON.stringify(bad)}`);
    }
    const kept = await call('PATCH', '/api/me', { studyGoal: 'Daily revision' });
    assert.equal(kept.data.user.dailyGoalMinutes, 45);
  });

  test('subjects: custom names are kept, tidied and de-duplicated', async () => {
    const r = await call('PATCH', '/api/me', {
      subjects: ['Physics', ' organic   chemistry ', 'PHYSICS', 'Organic Chemistry', ''],
    });
    assert.equal(r.status, 200);
    assert.deepEqual(r.data.user.subjects, ['Physics', 'organic chemistry']);
    const cleared = await call('PATCH', '/api/me', { subjects: [] });
    assert.deepEqual(cleared.data.user.subjects, []);
    const tooMany = await call('PATCH', '/api/me', {
      subjects: Array.from({ length: 31 }, (_, i) => `Subject ${i}`),
    });
    assert.equal(tooMany.status, 400);
    const tooLong = await call('PATCH', '/api/me', { subjects: ['x'.repeat(81)] });
    assert.equal(tooLong.status, 400);
    await call('PATCH', '/api/me', { subjects: ['Physics', 'Mathematics'] });
  });

  test('rejects invalid role and settings', async () => {
    assert.equal((await call('PATCH', '/api/me', { role: 'admin' })).status, 400);
    assert.equal((await call('PATCH', '/api/me', { settings: { haptics: 'yes' } })).status, 400);
  });

  test('reminder time is a minute of the day', async () => {
    const ok = await call('PATCH', '/api/me', { settings: { reminderMinutes: 1170 } });
    assert.equal(ok.data.user.settings.reminderMinutes, 1170);
    for (const bad of [-1, 1440, 7.5, '19:30']) {
      const r = await call('PATCH', '/api/me', { settings: { reminderMinutes: bad } });
      assert.equal(r.status, 400, String(bad));
    }
  });
});

describe('data collections', () => {
  test('docs: upsert, list, update, delete (and chat cascade)', async () => {
    const doc = {
      title: 'Physics 101',
      subject: 'Physics',
      pages: 128,
      kind: 'pdf',
      summary: 'Waves',
      topics: ['Waves'],
      addedAt: '2026-01-02T03:04:05.000Z',
    };
    const put = await call('PUT', '/api/docs/d1', doc);
    assert.equal(put.status, 200);
    assert.equal(put.data.addedAt, doc.addedAt);

    await call('PUT', '/api/chat/m1', { docId: 'd1', fromUser: true, text: 'hi', time: '2026-01-02T03:04:06.000Z' });
    await call('PUT', '/api/chat/m2', { docId: '', fromUser: false, text: 'general', source: 'general', citations: ['p. 1'] });

    // Re-saving keeps the original timestamp but takes the new fields.
    const upd = await call('PUT', '/api/docs/d1', { ...doc, title: 'Physics 101 v2', addedAt: '2030-01-01T00:00:00Z' });
    assert.equal(upd.data.title, 'Physics 101 v2');
    assert.equal(upd.data.addedAt, doc.addedAt);

    const list = await call('GET', '/api/docs');
    assert.equal(list.data.items.length, 1);

    assert.equal((await call('DELETE', '/api/docs/d1')).status, 200);
    const chat = await call('GET', '/api/chat');
    assert.deepEqual(chat.data.items.map((m) => m.id), ['m2']);
    assert.equal((await call('DELETE', '/api/docs/d1')).status, 404);

    assert.equal((await call('DELETE', '/api/chat?docId=')).status, 200);
    assert.equal((await call('GET', '/api/chat')).data.items.length, 0);
  });

  test('validation errors are 400s with a message', async () => {
    const r = await call('PUT', '/api/flashcards/f1', { front: '', back: 'x' });
    assert.equal(r.status, 400);
    assert.ok(r.data.error.message);
    assert.equal((await call('PUT', '/api/docs/bad id!', { title: 'x' })).status, 400);
    assert.equal((await call('PUT', '/api/docs/d9', { title: 'x', kind: 'exe' })).status, 400);
  });

  test('every collection round-trips and shows up in /bootstrap', async () => {
    const q = { id: 'q1', subject: 'Physics', topic: 'Waves', text: 'Q?', options: ['a', 'b'], correct: 0, explanation: '', difficulty: 2 };
    const puts = [
      ['notifications', 'n1', { title: 'Hello', body: 'World', read: false, time: '2026-01-01T00:00:00Z' }],
      ['flashcards', 'f1', { front: 'F', back: 'B', source: 'S', mastered: true, dueAt: '2026-02-01T00:00:00Z', intervalDays: 30, easeX100: 270, reps: 5, lapses: 1 }],
      ['attempts', 'a1', { title: 'Quiz', kind: 'test', questions: [q], answers: [0], durationSeconds: 30, negativeMarking: true, hideExplanations: true, date: '2026-01-01T00:00:00Z' }],
      ['quizzes', 'z1', { title: 'AI quiz', difficulty: 3, sourceNames: ['a.pdf'], questions: [q], sourceText: 'text', lastAnswers: [null], attempts: 1, bestPercent: 50, createdAt: '2026-01-01T00:00:00Z' }],
      ['classes', 'c1', { name: 'Physics', subject: 'Physics', section: 'A', room: '1', schedule: 'Mon', students: [{ id: 's1', name: 'Ann', average: 90, attendance: 95 }] }],
      ['lessons', 'l1', { classId: 'c1', title: 'Waves', subject: 'Physics', grade: '11', durationMinutes: 50, objectives: ['o'], sections: [{ title: 't', minutes: 5, body: 'b' }], createdAt: '2026-01-01T00:00:00Z' }],
      ['exams', 'e1', { classId: 'c1', title: 'Midterm', subject: 'Physics', status: 'grading', schoolName: 'N', durationMinutes: 60, questions: [q], submissions: [{ id: 'sub0' }], createdAt: '2026-01-01T00:00:00Z' }],
      ['papers', 'p1', { title: 'Term paper', subject: 'Physics', grade: '10', chapter: 'Waves', schoolName: 'N', durationMinutes: 90, instructions: 'Answer all', items: [{ id: 'i1', type: 'long', text: 'Explain', marks: 5 }], status: 'final', createdAt: '2026-01-01T00:00:00Z' }],
      ['bank', 'b1', { type: 'mcq', text: 'Unit of force?', options: ['N', 'J', 'W', 'Pa'], correct: 0, answer: '', explanation: 'Newton', subject: 'Physics', chapter: 'Forces', topic: 'Units', difficulty: 1, marks: 1, origin: 'ai', createdAt: '2026-01-01T00:00:00Z' }],
    ];
    for (const [name, id, body] of puts) {
      const r = await call('PUT', `/api/${name}/${id}`, body);
      assert.equal(r.status, 200, `${name}: ${JSON.stringify(r.data)}`);
    }
    assert.equal((await call('POST', '/api/notifications/read-all')).status, 200);

    const boot = await call('GET', '/api/bootstrap');
    assert.equal(boot.status, 200);
    assert.equal(boot.data.user.email, email);
    assert.equal(boot.data.notifications[0].read, true);
    assert.equal(boot.data.quizzes[0].lastAnswers[0], null);
    assert.equal(boot.data.classes[0].students[0].name, 'Ann');
    assert.equal(boot.data.exams[0].status, 'grading');
    assert.equal(boot.data.lessons[0].classId, 'c1');
    assert.equal(boot.data.papers[0].items[0].marks, 5);
    assert.equal(boot.data.papers[0].status, 'final');
    assert.equal(boot.data.bank[0].options[0], 'N');
    assert.equal(boot.data.bank[0].origin, 'ai');
    // Question sets are a student feature.
    assert.deepEqual(boot.data.qsets, []);
    assert.equal((await call('PUT', '/api/qsets/s1', { title: 'x' })).status, 403);
    assert.equal((await call('PUT', '/api/bank/b2', { text: 'x', type: 'essay' })).status, 400);
    assert.equal(boot.data.attempts[0].questions[0].text, 'Q?');
    assert.equal(boot.data.attempts[0].negativeMarking, true);
    assert.equal(boot.data.attempts[0].hideExplanations, true);
    assert.equal(boot.data.flashcards[0].mastered, true);
    assert.equal(boot.data.flashcards[0].dueAt, '2026-02-01T00:00:00.000Z');
    assert.equal(boot.data.flashcards[0].intervalDays, 30);
    assert.equal(boot.data.flashcards[0].easeX100, 270);
    assert.equal(boot.data.flashcards[0].reps, 5);
    // A card the scheduler has not seen yet is due now: no date, default ease.
    await call('PUT', '/api/flashcards/f2', { front: 'N', back: 'M' });
    const fresh = (await call('GET', '/api/flashcards')).data.items.find((c) => c.id === 'f2');
    assert.equal(fresh.dueAt, null);
    assert.equal(fresh.easeX100, 250);
    assert.equal((await call('PUT', '/api/flashcards/f2', { front: 'N', back: 'M', easeX100: 20 })).status, 400);
  });

  test('students keep question sets with answers and marking', async () => {
    const other = `test+qset${Date.now()}@studybuddy.test`;
    try {
      const reg = await call('POST', '/api/auth/register', { email: other, password, name: 'Stu', role: 'student' });
      const ver = await call('POST', '/api/auth/verify-email', { email: other, code: reg.data.devCode });
      const t = ver.data.accessToken;
      const body = {
        title: 'Cells',
        subject: 'Biology',
        sourceNames: ['cells.pdf'],
        sourceText: 'Cells are the unit of life.',
        items: [{ id: 'i1', type: 'short', text: 'What is a cell?', answer: 'The unit of life.' }],
        mode: 'manual',
        studentAnswers: { i1: { text: 'Smallest unit of life' } },
        evaluation: { i1: { marks: 2, max: 2, feedback: 'Good' } },
        submittedAt: '2026-01-02T00:00:00Z',
      };
      assert.equal((await call('PUT', '/api/qsets/s1', body, t)).status, 200);
      const boot = await call('GET', '/api/bootstrap', undefined, t);
      assert.equal(boot.data.qsets[0].studentAnswers.i1.text, 'Smallest unit of life');
      assert.equal(boot.data.qsets[0].evaluation.i1.marks, 2);
      assert.equal(boot.data.qsets[0].submittedAt, '2026-01-02T00:00:00.000Z');
      assert.equal((await call('PUT', '/api/qsets/s1', { ...body, mode: 'guess' }, t)).status, 400);
      assert.equal((await call('PUT', '/api/papers/p9', { title: 'x' }, t)).status, 403);
      assert.equal((await call('DELETE', '/api/qsets/s1', undefined, t)).status, 200);
    } finally {
      await pool.query('DELETE FROM users WHERE lower(email) = $1', [other]);
    }
  });

  test("one user can't see or touch another user's rows", async () => {
    const other = `test+other${Date.now()}@studybuddy.test`;
    try {
      const reg = await call('POST', '/api/auth/register', { email: other, password, name: 'Other' });
      const ver = await call('POST', '/api/auth/verify-email', { email: other, code: reg.data.devCode });
      const t = ver.data.accessToken;
      assert.deepEqual((await call('GET', '/api/flashcards', undefined, t)).data.items, []);
      assert.equal((await call('DELETE', '/api/flashcards/f1', undefined, t)).status, 404);
      // Same id under a different account is a separate row.
      await call('PUT', '/api/flashcards/f1', { front: 'mine', back: 'x' }, t);
      const mine = await call('GET', '/api/flashcards');
      assert.equal(mine.data.items[0].front, 'F');
    } finally {
      await pool.query('DELETE FROM users WHERE lower(email) = $1', [other]);
    }
  });
});

describe('password flows', () => {
  test('forgot → verify → reset (single use) → login with new password', async () => {
    const f = await call('POST', '/api/auth/forgot', { email }, null);
    assert.equal(f.status, 200);
    assert.match(f.data.devCode, /^\d{6}$/);

    assert.equal(
      (await call('POST', '/api/auth/verify-reset', { email, code: f.data.devCode === '000000' ? '111111' : '000000' }, null)).status,
      400,
    );
    const v = await call('POST', '/api/auth/verify-reset', { email, code: f.data.devCode }, null);
    assert.equal(v.status, 200);

    const newPassword = 'brand new passphrase';
    const r = await call('POST', '/api/auth/reset', { resetToken: v.data.resetToken, password: newPassword }, null);
    assert.equal(r.status, 200);
    const again = await call('POST', '/api/auth/reset', { resetToken: v.data.resetToken, password: 'another one 123' }, null);
    assert.equal(again.status, 401);

    // Old sessions are revoked, old password no longer works.
    assert.equal((await call('POST', '/api/auth/refresh', { refreshToken: tokens.refreshToken }, null)).status, 401);
    assert.equal((await call('POST', '/api/auth/login', { email, password }, null)).status, 401);
    const login = await call('POST', '/api/auth/login', { email, password: newPassword }, null);
    assert.equal(login.status, 200);
    tokens = login.data;
  });

  test('forgot does not reveal unknown addresses', async () => {
    const r = await call('POST', '/api/auth/forgot', { email: 'nobody@studybuddy.test' }, null);
    assert.equal(r.status, 200);
    assert.equal(r.data.devCode, undefined);
  });

  test('change password needs the current one', async () => {
    const bad = await call('POST', '/api/me/password', { currentPassword: 'nope nope nope', newPassword: 'whatever works 1' });
    assert.equal(bad.status, 401);
    const ok = await call('POST', '/api/me/password', { currentPassword: 'brand new passphrase', newPassword: 'whatever works 1' });
    assert.equal(ok.status, 200);
  });

  test('logout revokes the refresh token; delete account removes the user', async () => {
    const out = await call('POST', '/api/auth/logout', { refreshToken: tokens.refreshToken }, null);
    assert.equal(out.status, 200);
    assert.equal((await call('POST', '/api/auth/refresh', { refreshToken: tokens.refreshToken }, null)).status, 401);

    const login = await call('POST', '/api/auth/login', { email, password: 'whatever works 1' }, null);
    assert.equal(login.status, 200);
    const bad = await call('DELETE', '/api/me', { password: 'wrong' }, login.data.accessToken);
    assert.equal(bad.status, 401);
    const del = await call('DELETE', '/api/me', { password: 'whatever works 1' }, login.data.accessToken);
    assert.equal(del.status, 200);
    const gone = await pool.query('SELECT 1 FROM users WHERE lower(email) = $1', [email]);
    assert.equal(gone.rowCount, 0);
  });
});
