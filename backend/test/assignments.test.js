// Teacher → student assignments: assigning an exam to a class, taking it, the
// server-side grading, deadlines and what the teacher sees afterwards.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { pool } from '../src/lib/db.js';

const tag = `asg${Date.now()}`;
const password = 'correct horse battery';
let base;
let server;

async function call(method, path, body, token) {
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

async function signUp(label, role) {
  const email = `${tag}+${label}@studybuddy.test`;
  const reg = await call('POST', '/api/auth/register', { email, password, name: `User ${label}`, role });
  assert.equal(reg.status, 201);
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  assert.equal(ver.status, 200);
  return { email, ...ver.data, token: ver.data.accessToken };
}

const questions = [
  { id: 'q1', topic: 'Waves', text: 'Unit of frequency?', options: ['Hz', 'W', 'Pa'], correct: 0, marks: 1 },
  { id: 'q2', topic: 'Waves', text: 'Speed of light?', options: ['3e8', '3e6', '3e4'], correct: 0, marks: 2 },
  { id: 'q3', topic: 'Heat', text: 'Boiling point of water (C)?', options: ['50', '100', '150'], correct: 1, marks: 1 },
];

const exam = (over = {}) => ({
  classId: 'c1',
  title: 'Waves quiz',
  subject: 'Physics',
  status: 'ready',
  durationMinutes: 20,
  questions,
  assigned: true,
  dueAt: null,
  ...over,
});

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

describe('assignments', () => {
  let teacher;
  let ann;
  let bob;
  let outsider;
  let ref;

  before(async () => {
    teacher = await signUp('teacher', 'teacher');
    ann = await signUp('ann', 'student');
    bob = await signUp('bob', 'student');
    outsider = await signUp('out', 'student');
    const cls = await call('PUT', '/api/classes/c1', { name: 'Physics 11A', subject: 'Physics' }, teacher.token);
    assert.equal(cls.status, 200);
    for (const s of [ann, bob]) {
      const j = await call('POST', '/api/enrollments', { code: cls.data.joinCode }, s.token);
      assert.equal(j.status, 201);
    }
  });

  test('an unassigned exam is invisible to students', async () => {
    const put = await call('PUT', '/api/exams/e1', exam({ assigned: false }), teacher.token);
    assert.equal(put.status, 200);
    assert.equal(put.data.assigned, false);
    const list = await call('GET', '/api/assignments', undefined, ann.token);
    assert.deepEqual(list.data.items, []);
  });

  test('assigning needs a class and complete questions', async () => {
    const noClass = await call('PUT', '/api/exams/e2', exam({ classId: 'nope' }), teacher.token);
    assert.equal(noClass.status, 404);
    const noQs = await call('PUT', '/api/exams/e2', exam({ questions: [] }), teacher.token);
    assert.equal(noQs.data.error.code, 'no_questions');
    const bad = await call(
      'PUT',
      '/api/exams/e2',
      exam({ questions: [{ ...questions[0], correct: 7 }] }),
      teacher.token,
    );
    assert.equal(bad.data.error.code, 'bad_question');
  });

  test('assigning lists it for enrolled students and notifies them', async () => {
    const due = new Date(Date.now() + 86_400_000).toISOString();
    const put = await call('PUT', '/api/exams/e1', exam({ dueAt: due }), teacher.token);
    assert.equal(put.status, 200);
    assert.equal(put.data.assigned, true);
    assert.equal(put.data.dueAt, due);

    const list = await call('GET', '/api/assignments', undefined, ann.token);
    assert.equal(list.data.items.length, 1);
    const a = list.data.items[0];
    ref = a.ref;
    assert.equal(a.title, 'Waves quiz');
    assert.equal(a.className, 'Physics 11A');
    assert.equal(a.questionCount, 3);
    assert.equal(a.totalMarks, 4);
    assert.equal(a.submission, null);
    assert.equal(JSON.stringify(a).includes('correct'), false);

    const boot = await call('GET', '/api/bootstrap', undefined, bob.token);
    assert.equal(boot.data.assignments.length, 1);
    assert.ok(boot.data.notifications.some((n) => n.title === 'New test: Waves quiz'));

    // Saving the exam again does not notify twice.
    await call('PUT', '/api/exams/e1', exam({ dueAt: due, title: 'Waves quiz' }), teacher.token);
    const again = await call('GET', '/api/notifications', undefined, ann.token);
    assert.equal(again.data.items.filter((n) => n.title.startsWith('New test')).length, 1);
  });

  test('students outside the class see nothing and cannot open it', async () => {
    const list = await call('GET', '/api/assignments', undefined, outsider.token);
    assert.deepEqual(list.data.items, []);
    assert.equal((await call('GET', `/api/assignments/${ref}`, undefined, outsider.token)).status, 404);
    assert.equal(
      (await call('POST', `/api/assignments/${ref}/submit`, { answers: [0, 0, 1] }, outsider.token)).status,
      404,
    );
    assert.equal((await call('GET', '/api/assignments', undefined, teacher.token)).status, 403);
  });

  test('the paper has no answer key', async () => {
    const paper = await call('GET', `/api/assignments/${ref}`, undefined, ann.token);
    assert.equal(paper.status, 200);
    assert.equal(paper.data.questions.length, 3);
    assert.equal(paper.data.questions.some((q) => 'correct' in q), false);
    assert.equal(paper.data.answers, undefined);
  });

  test('the server grades, once, and hides the key until the deadline', async () => {
    const bad = await call('POST', `/api/assignments/${ref}/submit`, { answers: [0] }, ann.token);
    assert.equal(bad.data.error.code, 'bad_answers');
    const range = await call('POST', `/api/assignments/${ref}/submit`, { answers: [0, 9, 1] }, ann.token);
    assert.equal(range.data.error.code, 'bad_answers');

    const ok = await call(
      'POST',
      `/api/assignments/${ref}/submit`,
      { answers: [0, 1, 1], durationSeconds: 300, score: 999 },
      ann.token,
    );
    assert.equal(ok.status, 201);
    assert.equal(ok.data.score, 2); // q1 (1) + q3 (1); q2 wrong
    assert.equal(ok.data.total, 4);
    assert.equal(ok.data.revealed, false);
    assert.equal(ok.data.correct, undefined);

    const twice = await call('POST', `/api/assignments/${ref}/submit`, { answers: [0, 0, 1] }, ann.token);
    assert.equal(twice.status, 409);
    assert.equal(twice.data.error.code, 'already_submitted');

    const list = await call('GET', '/api/assignments', undefined, ann.token);
    assert.equal(list.data.items[0].submission.score, 2);
    const paper = await call('GET', `/api/assignments/${ref}`, undefined, ann.token);
    assert.deepEqual(paper.data.answers, [0, 1, 1]);
    assert.equal(paper.data.questions.some((q) => 'correct' in q), false);
  });

  test('the teacher sees online results; the class list is per student', async () => {
    const mine = await call('GET', '/api/submissions', undefined, teacher.token);
    assert.equal(mine.data.items.length, 1);
    assert.equal(mine.data.items[0].examId, 'e1');
    assert.equal(mine.data.items[0].studentName, 'User ann');
    assert.deepEqual(mine.data.items[0].answers, [0, 1, 1]);
    assert.equal((await call('GET', '/api/submissions', undefined, ann.token)).status, 403);

    // Teacher re-saving the exam must not drop or alter online results.
    await call('PUT', '/api/exams/e1', exam({ title: 'Waves quiz v2' }), teacher.token);
    const after = await call('GET', '/api/submissions', undefined, teacher.token);
    assert.equal(after.data.items.length, 1);

    const boot = await call('GET', '/api/bootstrap', undefined, teacher.token);
    assert.equal(boot.data.examSubmissions.length, 1);
    const bobList = await call('GET', '/api/assignments', undefined, bob.token);
    assert.equal(bobList.data.items[0].submission, null);
  });

  test('an unassigned exam disappears again; a closed one rejects answers', async () => {
    await call('PUT', '/api/exams/e1', exam({ assigned: false }), teacher.token);
    assert.deepEqual((await call('GET', '/api/assignments', undefined, bob.token)).data.items, []);

    // Past due: closed to people who have not submitted; answers revealed to those who did.
    const past = new Date(Date.now() - 3_600_000).toISOString();
    await call('PUT', '/api/exams/e1', exam({ dueAt: past }), teacher.token);
    const closed = await call('POST', `/api/assignments/${ref}/submit`, { answers: [0, 0, 1] }, bob.token);
    assert.equal(closed.status, 403);
    assert.equal(closed.data.error.code, 'assignment_closed');
    assert.equal((await call('GET', `/api/assignments/${ref}`, undefined, bob.token)).status, 403);

    const review = await call('GET', `/api/assignments/${ref}`, undefined, ann.token);
    assert.equal(review.status, 200);
    assert.deepEqual(
      review.data.questions.map((q) => q.correct),
      [0, 0, 1],
    );
  });

  test('leaving the class removes the assignment', async () => {
    await call('PUT', '/api/exams/e1', exam({ dueAt: null }), teacher.token);
    const list = await call('GET', '/api/assignments', undefined, bob.token);
    assert.equal(list.data.items.length, 1);
    const code = list.data.items[0].classCode;
    assert.equal((await call('DELETE', `/api/enrollments/${code}`, undefined, bob.token)).status, 200);
    assert.deepEqual((await call('GET', '/api/assignments', undefined, bob.token)).data.items, []);
  });

  test('deleting the exam deletes its results', async () => {
    assert.equal((await call('DELETE', '/api/exams/e1', undefined, teacher.token)).status, 200);
    assert.deepEqual((await call('GET', '/api/submissions', undefined, teacher.token)).data.items, []);
  });
});
