// Live end-to-end check: starts the production server (`next start`, building first when there is no
// build yet), drives it over HTTP, then reads the database directly to confirm what was stored. Uses
// throwaway accounts and deletes them at the end. It never prints configuration or secrets.
//
//   npm run verify:live                 build if needed, start on a free port, verify, stop
//   npm run verify:live -- --build      force a fresh `next build` first
//   npm run verify:live -- --url http://127.0.0.1:4000
//                                       verify an already running server instead of starting one. It must
//                                       use the same DATABASE_URL (the script reads the database directly).
//                                       Creates and deletes throwaway accounts: don't point it at production.
import { spawn, spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { createServer } from 'node:net';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { pool } from '../src/lib/db.js';
import { hashPassword } from '../src/lib/security.js';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const nextBin = join(root, 'node_modules', 'next', 'dist', 'bin', 'next');
const args = process.argv.slice(2);
const urlArg = args.includes('--url') ? args[args.indexOf('--url') + 1] : null;
if (args.includes('--url') && !urlArg) {
  console.error('--url needs a value, e.g. --url http://127.0.0.1:4000');
  process.exit(2);
}

const freePort = () =>
  new Promise((resolve, reject) => {
    const s = createServer();
    s.once('error', reject);
    s.listen(0, '127.0.0.1', () => {
      const { port } = s.address();
      s.close(() => resolve(port));
    });
  });

const base = urlArg ? urlArg.replace(/\/+$/, '') : `http://127.0.0.1:${await freePort()}`;

const tag = `live${Date.now()}`;
const password = 'correct horse battery';
const results = [];

const check = (name, ok, detail = '') => {
  results.push(ok);
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? `  — ${detail}` : ''}`);
};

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
  return { status: res.status, data: await res.json().catch(() => ({})) };
}

async function signUp(label, role) {
  const email = `${tag}+${label}@studybuddy.test`;
  const reg = await call('POST', '/api/auth/register', { email, password, name: `${label} ${role}`, role });
  let session;
  if (reg.data.devCode) {
    session = (await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode })).data;
  } else {
    // `next start` always runs in production mode, where the API never hands out one-time codes, and
    // without a mail server register answers 503 before saving anything. Create the verified account
    // directly (hashed like register does) and sign in through the API. The register and verify-email
    // endpoints themselves are covered by the test suite.
    if (reg.data.error?.code === 'mail_unavailable') {
      await pool.query(
        'INSERT INTO users (email, password_hash, name, role, email_verified) VALUES ($1, $2, $3, $4, true)',
        [email, await hashPassword(password), `${label} ${role}`, role],
      );
    } else {
      await pool.query('UPDATE users SET email_verified = true WHERE lower(email) = $1', [email]);
    }
    session = (await call('POST', '/api/auth/login', { email, password })).data;
  }
  return { email, token: session.accessToken, refresh: session.refreshToken, id: session.user.id };
}

const one = async (sql, params) => (await pool.query(sql, params)).rows[0];

let server = null;
if (!urlArg) {
  if (args.includes('--build') || !existsSync(join(root, '.next', 'BUILD_ID'))) {
    console.log('Building (next build)...');
    const built = spawnSync(process.execPath, [nextBin, 'build'], { cwd: root, stdio: 'inherit', env: process.env });
    if (built.status !== 0) {
      console.error('next build failed');
      process.exit(1);
    }
  }
  server = spawn(process.execPath, [nextBin, 'start', '--port', new URL(base).port], {
    cwd: root,
    // SMTP off: sign-ups answer with `devCode` instead of sending mail. A high auth limit: the script
    // signs up more accounts from one address than production allows.
    env: { ...process.env, NODE_ENV: 'production', SMTP_HOST: '', AUTH_RATE_LIMIT: '100000' },
    stdio: ['ignore', 'ignore', 'pipe'],
  });
  server.stderr.on('data', (d) => process.stderr.write(d));
}
let up = false;
for (let i = 0; i < 80 && !up; i++) {
  try {
    up = (await fetch(base + '/health')).ok;
  } catch {}
  if (!up) await new Promise((r) => setTimeout(r, 500));
}
if (!up) {
  console.error(`Server did not become healthy at ${base}`);
  server?.kill();
  await pool.end();
  process.exit(1);
}

try {
  console.log('\n── Sign-up & what is stored ──');
  const teacher = await signUp('teacher', 'teacher');
  const student = await signUp('student', 'student');
  const other = await signUp('other-teacher', 'teacher');

  const u = await one('SELECT role, email_verified, password_hash, failed_logins, locked_until FROM users WHERE id = $1', [teacher.id]);
  check('teacher row stored with role=teacher, verified', u.role === 'teacher' && u.email_verified === true);
  check('password stored as bcrypt hash, not plain text', /^\$2[aby]\$/.test(u.password_hash) && !u.password_hash.includes(password));
  const rt = await one('SELECT token_hash, session_id FROM refresh_tokens WHERE user_id = $1', [teacher.id]);
  check('refresh token stored hashed (not the raw token)', rt.token_hash !== teacher.refresh && rt.token_hash.length >= 40);
  check('session id assigned', !!rt.session_id);

  console.log('\n── Roles ──');
  check('no token → 401', (await call('GET', '/api/classes')).status === 401);
  check('garbage token → 401', (await call('GET', '/api/classes', undefined, 'x.y.z')).status === 401);
  check('student blocked from classes (403)', (await call('GET', '/api/classes', undefined, student.token)).status === 403);
  check('student cannot create a class (403)', (await call('PUT', '/api/classes/hack1', { name: 'x' }, student.token)).status === 403);
  check('student cannot create exams/lessons (403)',
    (await call('PUT', '/api/exams/e1', { title: 'x' }, student.token)).status === 403 &&
    (await call('PUT', '/api/lessons/l1', { title: 'x' }, student.token)).status === 403);
  check('teacher blocked from student enrolments (403)', (await call('GET', '/api/enrollments', undefined, teacher.token)).status === 403);
  const sw = await call('PATCH', '/api/me', { role: 'teacher' }, student.token);
  check('student cannot promote self to teacher', sw.status === 403 && sw.data.error.code === 'role_locked');
  check('role unchanged in DB', (await one('SELECT role FROM users WHERE id=$1', [student.id])).role === 'student');

  console.log('\n── Teacher creates a class ──');
  const put = await call('PUT', '/api/classes/c-live-1', {
    name: 'Physics 101', subject: 'Physics', section: 'A', room: 'R12', schedule: 'Mon 9:00',
    joinCode: 'HACKED22',
  }, teacher.token);
  check('class created', put.status === 200 || put.status === 201, `status ${put.status}`);
  const row = await one('SELECT user_id, name, subject, join_code FROM classes WHERE id = $1', ['c-live-1']);
  check('class stored under the teacher account', row?.user_id === teacher.id && row.name === 'Physics 101');
  check('join code is server-generated (client value ignored)', /^[A-HJ-NP-Z2-9]{8}$/.test(row.join_code) && row.join_code !== 'HACKED22', row.join_code);
  const code = row.join_code;

  console.log('\n── Ownership isolation ──');
  check('other teacher cannot see the class', ((await call('GET', '/api/classes', undefined, other.token)).data.items ?? []).length === 0);
  const steal = await call('PUT', '/api/classes/c-live-1', { name: 'Stolen' }, other.token);
  const after = await one('SELECT user_id, name FROM classes WHERE user_id = $1 AND id = $2', [teacher.id, 'c-live-1']);
  check('other teacher cannot overwrite it', after.name === 'Physics 101', `status ${steal.status}`);
  check('other teacher cannot delete it', (await call('DELETE', '/api/classes/c-live-1', undefined, other.token)).status !== 200 ||
    !!(await one('SELECT 1 FROM classes WHERE user_id=$1 AND id=$2', [teacher.id, 'c-live-1'])));
  check('other teacher cannot read members', (await call('GET', '/api/classes/c-live-1/members', undefined, other.token)).status === 404);
  check('other teacher cannot regenerate code', (await call('POST', '/api/classes/c-live-1/regenerate-code', {}, other.token)).status === 404);

  console.log('\n── Student joins with the code ──');
  check('wrong code refused (404)', (await call('POST', '/api/enrollments', { code: 'ZZZZZZZZ' }, student.token)).status === 404);
  check('malformed code refused (400)', (await call('POST', '/api/enrollments', { code: 'abc' }, student.token)).status === 400);
  const spaced = `${code.slice(0, 4)}-${code.slice(4)}`.toLowerCase();
  const join = await call('POST', '/api/enrollments', { code: spaced }, student.token);
  check('join with lower-case, dashed code works', join.status === 201 && join.data.name === 'Physics 101', `status ${join.status}`);
  await call('POST', '/api/enrollments', { code }, student.token);
  const members = await pool.query('SELECT * FROM class_members WHERE class_id = $1', ['c-live-1']);
  check('exactly one class_members row (join twice is idempotent)', members.rowCount === 1);
  check('row links the right teacher and student', members.rows[0].teacher_id === teacher.id && members.rows[0].student_id === student.id);
  const list = await call('GET', '/api/enrollments', undefined, student.token);
  check('student sees the class with teacher name', list.data.items.length === 1 && list.data.items[0].teacherName === 'teacher teacher');
  const boot = await call('GET', '/api/bootstrap', undefined, student.token);
  check('bootstrap gives student enrollments, no teacher data', boot.data.enrollments.length === 1 && boot.data.classes.length === 0);
  const mem = await call('GET', '/api/classes/c-live-1/members', undefined, teacher.token);
  check('teacher sees the student in members', mem.data.items.length === 1 && mem.data.items[0].email === student.email);
  check('member list never exposes password hash', !JSON.stringify(mem.data).includes('$2'));

  console.log('\n── Regenerate / remove / leave ──');
  const regen = await call('POST', '/api/classes/c-live-1/regenerate-code', {}, teacher.token);
  check('new code issued and stored', regen.data.joinCode !== code && (await one('SELECT join_code FROM classes WHERE id=$1', ['c-live-1'])).join_code === regen.data.joinCode);
  const old = await call('POST', '/api/enrollments', { code }, (await signUp('late-student', 'student')).token);
  check('old code no longer works', old.status === 404);
  check('existing member kept after regenerate', (await pool.query('SELECT 1 FROM class_members WHERE class_id=$1', ['c-live-1'])).rowCount === 1);
  const rm = await call('DELETE', `/api/classes/c-live-1/members/${student.id}`, undefined, teacher.token);
  check('teacher removes student → row deleted', rm.status === 200 && (await pool.query('SELECT 1 FROM class_members WHERE class_id=$1', ['c-live-1'])).rowCount === 0);
  await call('POST', '/api/enrollments', { code: regen.data.joinCode }, student.token);
  const leave = await call('DELETE', `/api/enrollments/${regen.data.joinCode}`, undefined, student.token);
  check('student leaves → row deleted', leave.status === 200 && (await pool.query('SELECT 1 FROM class_members WHERE class_id=$1', ['c-live-1'])).rowCount === 0);
  await call('POST', '/api/enrollments', { code: regen.data.joinCode }, student.token);
  await call('DELETE', '/api/classes/c-live-1', undefined, teacher.token);
  check('deleting the class cascades to enrolments', (await pool.query('SELECT 1 FROM class_members WHERE class_id=$1', ['c-live-1'])).rowCount === 0);

  console.log('\n── Sessions / devices ──');
  const login2 = await call('POST', '/api/auth/login', { email: student.email, password }, undefined, { 'user-agent': 'Mozilla/5.0 (Windows NT 10.0) Chrome/120' });
  check('second login creates a second session row', (await pool.query('SELECT 1 FROM refresh_tokens WHERE user_id=$1 ', [student.id])).rowCount === 2);
  const sess = await call('GET', '/api/me/sessions', undefined, student.token);
  check('sessions list: 2 devices, one flagged current', sess.data.items.length === 2 && sess.data.items.filter((s) => s.current).length === 1);
  const otherSession = sess.data.items.find((s) => !s.current);
  check('device label is readable', /Chrome on Windows/.test(otherSession.device), otherSession.device);
  const rev = await call('DELETE', `/api/me/sessions/${otherSession.id}`, undefined, student.token);
  check('revoke other device → 200', rev.status === 200);
  const dead = await call('GET', '/api/me', undefined, login2.data.accessToken);
  check('revoked device is rejected immediately', dead.status === 401 && dead.data.error.code === 'session_revoked');
  check('revoked session row deleted from DB', (await pool.query('SELECT 1 FROM refresh_tokens WHERE user_id=$1 AND session_id=$2', [student.id, otherSession.id])).rowCount === 0);
  check('cannot revoke someone else\'s session', (await call('DELETE', `/api/me/sessions/${otherSession.id}`, undefined, teacher.token)).status === 404);

  console.log('\n── Password change ──');
  const login3 = await call('POST', '/api/auth/login', { email: student.email, password });
  const pw = await call('POST', '/api/me/password', { currentPassword: 'wrong-wrong-wrong', newPassword: 'another long phrase 1' }, student.token);
  check('wrong current password refused', pw.status === 401);
  const before = (await one('SELECT password_hash FROM users WHERE id=$1', [student.id])).password_hash;
  const pw2 = await call('POST', '/api/me/password', { currentPassword: password, newPassword: 'another long phrase 1' }, student.token);
  const afterHash = (await one('SELECT password_hash FROM users WHERE id=$1', [student.id])).password_hash;
  check('password changed; new hash stored', pw2.status === 200 && afterHash !== before && /^\$2/.test(afterHash));
  check('current device stays signed in', (await call('GET', '/api/me', undefined, student.token)).status === 200);
  check('other devices signed out', (await call('GET', '/api/me', undefined, login3.data.accessToken)).status === 401);
  check('old password no longer logs in', (await call('POST', '/api/auth/login', { email: student.email, password })).status === 401);
  check('new password logs in', (await call('POST', '/api/auth/login', { email: student.email, password: 'another long phrase 1' })).status === 200);

  console.log('\n── Brute-force lockout ──');
  let last;
  for (let i = 0; i < 8; i++) last = await call('POST', '/api/auth/login', { email: other.email, password: 'nope-nope-nope-1' });
  const lk = await one('SELECT failed_logins, locked_until FROM users WHERE id=$1', [other.id]);
  check('8 failures set locked_until in DB', !!lk.locked_until && new Date(lk.locked_until) > new Date(), String(lk.locked_until));
  const locked = await call('POST', '/api/auth/login', { email: other.email, password });
  check('correct password refused while locked (429)', locked.status === 429 && locked.data.error.code === 'account_locked');

  console.log('\n── Question papers, bank and question sets ──');
  const paperItems = [
    { id: 'q1', type: 'mcq', text: 'Unit of force?', options: ['Newton', 'Joule', 'Watt', 'Pascal'], correct: 0, marks: 1 },
    { id: 'q2', type: 'long', text: 'Explain Newton’s second law with an example.', answer: 'F = ma …', marks: 5 },
  ];
  const paper = await call('PUT', '/api/papers/pp-live-1', {
    title: 'Physics midterm', subject: 'Physics', grade: 'Grade 9', chapter: 'Forces', durationMinutes: 90,
    items: paperItems, status: 'final',
  }, teacher.token);
  check('teacher saves a question paper', paper.status === 200 || paper.status === 201, `status ${paper.status}`);
  const prow = await one('SELECT user_id, title, duration_minutes, status, jsonb_array_length(items) AS n FROM question_papers WHERE id = $1', ['pp-live-1']);
  check('paper stored with its items under the teacher', prow?.user_id === teacher.id && prow.n === 2 && prow.duration_minutes === 90 && prow.status === 'final');
  check('other teacher cannot see the paper', ((await call('GET', '/api/papers', undefined, other.token)).data.items ?? []).length === 0);
  await call('PUT', '/api/papers/pp-live-1', { title: 'Stolen' }, other.token);
  check('other teacher cannot overwrite it', (await one('SELECT title FROM question_papers WHERE user_id=$1 AND id=$2', [teacher.id, 'pp-live-1'])).title === 'Physics midterm');
  check('student cannot save papers or bank questions (403)',
    (await call('PUT', '/api/papers/pp-x', { title: 'x' }, student.token)).status === 403 &&
    (await call('PUT', '/api/bank/b-x', { text: 'x' }, student.token)).status === 403);
  const bq = await call('PUT', '/api/bank/b-live-1', {
    type: 'short', text: 'Define inertia.', answer: 'Resistance to a change in motion.', subject: 'Physics',
    chapter: 'Forces', topic: 'Inertia', difficulty: 1, marks: 2, origin: 'ai',
  }, teacher.token);
  const brow = await one('SELECT user_id, type, chapter, topic, difficulty, origin FROM bank_questions WHERE id = $1', ['b-live-1']);
  check('bank question stored with chapter/topic/difficulty', (bq.status === 200 || bq.status === 201) &&
    brow?.user_id === teacher.id && brow.type === 'short' && brow.topic === 'Inertia' && brow.difficulty === 1 && brow.origin === 'ai');
  check('bad difficulty refused (400)', (await call('PUT', '/api/bank/b-live-2', { text: 'x', difficulty: 7 }, teacher.token)).status === 400);
  const tboot = await call('GET', '/api/bootstrap', undefined, teacher.token);
  check('teacher bootstrap returns papers and bank, no question sets',
    tboot.data.papers?.length === 1 && tboot.data.papers[0].items.length === 2 && tboot.data.bank?.length === 1 && tboot.data.qsets?.length === 0);

  const qs = await call('PUT', '/api/qsets/qs-live-1', {
    title: 'Forces notes', subject: 'Physics', sourceNames: ['forces.pdf'], items: paperItems, mode: 'manual',
    studentAnswers: { q1: { choice: 0 }, q2: { text: 'Force equals mass times acceleration.' } },
    evaluation: { q2: { marks: 3.5, max: 5, feedback: 'Add an example.' } }, submittedAt: new Date().toISOString(),
  }, student.token);
  const qrow = await one("SELECT user_id, mode, student_answers->'q2'->>'text' AS a, (evaluation->'q2'->>'marks')::numeric AS m, submitted_at FROM question_sets WHERE id = $1", ['qs-live-1']);
  check('student saves a question set with own answers and AI marks', (qs.status === 200 || qs.status === 201) &&
    qrow?.user_id === student.id && qrow.mode === 'manual' && qrow.a.startsWith('Force equals') && Number(qrow.m) === 3.5 && !!qrow.submitted_at);
  check('teacher cannot save question sets (403)', (await call('PUT', '/api/qsets/qs-x', { title: 'x' }, teacher.token)).status === 403);
  check('student bootstrap returns the set', (await call('GET', '/api/bootstrap', undefined, student.token)).data.qsets?.length === 1);

  const quizCap = await call('POST', '/api/subscription/usage/reserve', { questionCount: 60, difficulty: 2, files: [{ kind: 'pdf', bytes: 1000 }] }, student.token);
  check('a 60-question quiz is over the Free cap (402)', quizCap.status === 402, `status ${quizCap.status}`);
  const setTicket = await call('POST', '/api/subscription/usage/reserve', { questionCount: 60, difficulty: 2, files: [], kind: 'set' }, student.token);
  check('a question set has no question cap and needs no files (201)', setTicket.status === 201 && !!setTicket.data.reservationId, `status ${setTicket.status}`);

  check('deleting a paper removes the row', (await call('DELETE', '/api/papers/pp-live-1', undefined, teacher.token)).status === 200 &&
    !(await one('SELECT 1 FROM question_papers WHERE user_id = $1 AND id = $2', [teacher.id, 'pp-live-1'])));

  console.log('\n── Account deletion ──');
  const del = await call('DELETE', '/api/me', { password: 'another long phrase 1' }, student.token);
  check('delete account → user row gone', del.status === 200 && !(await one('SELECT 1 FROM users WHERE id=$1', [student.id])));
  check('its sessions are gone', (await pool.query('SELECT 1 FROM refresh_tokens WHERE user_id=$1', [student.id])).rowCount === 0);
  check('old token now rejected', (await call('GET', '/api/me', undefined, student.token)).status === 401);
  check('its question sets are gone', (await pool.query('SELECT 1 FROM question_sets WHERE user_id=$1', [student.id])).rowCount === 0);
} catch (e) {
  console.error('\nSCRIPT ERROR:', e);
  results.push(false);
} finally {
  await pool.query('DELETE FROM users WHERE email LIKE $1', [`${tag}+%`]);
  const left = await one('SELECT count(*)::int AS n FROM users WHERE email LIKE $1', [`${tag}+%`]);
  console.log(`\nCleanup: ${left.n} test users left`);
  server?.kill();
  await pool.end();
  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} checks passed`);
  process.exit(failed ? 1 : 0);
}
