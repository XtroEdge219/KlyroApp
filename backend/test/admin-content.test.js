// Admin content pages: Questions (papers / sets / bank), Classes, Library, App errors, Custom AI access and the
// per-account data export. Every change an admin makes here must land in the audit log.
import assert from 'node:assert/strict';
import { after, before, describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { config } from '../src/lib/config.js';
import { pool } from '../src/lib/db.js';
import { resetLimits } from '../src/lib/ratelimit.js';
import { hashPassword } from '../src/lib/security.js';
import { reserveGeneration, trialKey } from '../src/lib/subscriptions.js';

const tag = `cnt${Date.now()}`;
const password = 'correct horse battery';
let base;
let server;
let token;
let adminEmail;
const emails = [];
let savedCustomAi = null;
const realCustomEmails = [...config.ai.customEmails];

async function call(method, path, body, bearer) {
  const res = await fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', ...(bearer ? { authorization: `Bearer ${bearer}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const type = res.headers.get('content-type') ?? '';
  const data = type.includes('json') ? await res.json().catch(() => ({})) : Buffer.from(await res.arrayBuffer());
  return { status: res.status, data, headers: res.headers };
}
const api = (path) => call('GET', `/api/admin${path}`, undefined, token);
const admin = (method, path, body) => call(method, `/api/admin${path}`, body, token);

async function signUp(label, role) {
  const email = `${tag}+${label}@studybuddy.test`;
  emails.push(email);
  const reg = await call('POST', '/api/auth/register', { email, password, name: `Person ${label}`, role });
  assert.equal(reg.status, 201);
  const ver = await call('POST', '/api/auth/verify-email', { email, code: reg.data.devCode });
  assert.equal(ver.status, 200);
  return { email, id: ver.data.user.id, token: ver.data.accessToken };
}

async function lastAudit(action) {
  const { rows } = await pool.query(
    'SELECT target_type, target_id, target_label, details FROM admin_audit_log WHERE admin_email = $1 AND action = $2 ORDER BY id DESC LIMIT 1',
    [adminEmail, action],
  );
  return rows[0] ?? null;
}

// One PNG pixel.
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64');
let sam; // student
let tia; // teacher
let ola; // other student

before(async () => {
  await resetLimits('admin-login:');
  server = createApp().listen(0);
  await new Promise((r) => server.once('listening', r));
  base = `http://127.0.0.1:${server.address().port}`;
  adminEmail = `${tag}+admin@studybuddy.test`;
  await pool.query('INSERT INTO admins (email, password_hash, name) VALUES ($1, $2, $3)', [adminEmail, await hashPassword(password), 'Content admin']);
  token = (await call('POST', '/api/admin/auth/login', { email: adminEmail, password })).data.token;
  savedCustomAi = (await pool.query("SELECT value FROM app_settings WHERE key = 'custom_ai'")).rows[0] ?? null;
  await pool.query("DELETE FROM app_settings WHERE key = 'custom_ai'");
  config.ai.customEmails = [];

  sam = await signUp('sam', 'student');
  ola = await signUp('ola', 'student');
  tia = await signUp('tia', 'teacher');

  const mcq = { id: 'i1', type: 'mcq', text: 'Speed of light?', options: ['3e8 m/s', '340 m/s'], correct: 0, marks: 1 };
  const long = { id: 'i2', type: 'long', text: 'Explain refraction.', answer: 'Bending of light', marks: 4 };
  await pool.query(
    `INSERT INTO question_papers (user_id, id, title, subject, status, items, instructions)
     VALUES ($1, 'p1', 'Optics midterm', 'Physics', 'final', $2, 'Answer all questions.')`,
    [tia.id, JSON.stringify([mcq, long])],
  );
  await pool.query(
    `INSERT INTO bank_questions (user_id, id, type, text, options, correct, subject, origin, difficulty)
     VALUES ($1, 'b1', 'mcq', 'Unit of force?', '["newton","joule"]', 0, 'Physics', 'ai', 3)`,
    [tia.id],
  );
  await pool.query(
    `INSERT INTO question_sets (user_id, id, title, subject, items, mode, student_answers, evaluation, source_text, submitted_at)
     VALUES ($1, 's1', 'Light chapter', 'Physics', $2, 'ai', $3, $4, 'Light travels in straight lines.', now())`,
    [
      sam.id,
      JSON.stringify([mcq, long]),
      JSON.stringify({ i1: { choice: 0 }, i2: { text: 'It bends' } }),
      JSON.stringify({ i1: { marks: 1, max: 1 }, i2: { marks: 2, max: 4, feedback: 'Mention the normal.' } }),
    ],
  );
  await pool.query(`INSERT INTO classes (user_id, id, name, subject, join_code) VALUES ($1, 'c1', 'Physics 9', 'Physics', $2)`, [
    tia.id,
    `${tag.slice(-6).toUpperCase()}`,
  ]);
  await pool.query(`INSERT INTO class_members (teacher_id, class_id, student_id) VALUES ($1, 'c1', $2), ($1, 'c1', $3)`, [tia.id, sam.id, ola.id]);
  await pool.query(
    `INSERT INTO exams (user_id, id, class_id, title, assigned, questions) VALUES ($1, 'e1', 'c1', 'Quiz 1', true, $2)`,
    [tia.id, JSON.stringify([{ id: 'q1', text: 'Q', options: ['a', 'b'], correct: 0, marks: 1 }])],
  );
  await pool.query(`INSERT INTO exam_submissions (teacher_id, exam_id, student_id, score, total) VALUES ($1, 'e1', $2, 3, 4)`, [tia.id, sam.id]);
  await pool.query(
    `INSERT INTO library_docs (user_id, id, title, subject, kind, pages, content) VALUES ($1, 'd1', 'Optics notes', 'Physics', 'image', 1, $2)`,
    [sam.id, `${tag} Snell's law relates the angles of incidence and refraction.`],
  );
  await pool.query(`INSERT INTO doc_scans (user_id, doc_id, page, content_type, data) VALUES ($1, 'd1', 1, 'image/png', $2)`, [sam.id, PNG]);
  await pool.query(
    `INSERT INTO study_sessions (user_id, id, subject, start_date, start_time) VALUES ($1, 'ss1', 'Physics', '2026-12-12', '16:00')`,
    [sam.id],
  );
});

after(async () => {
  config.ai.customEmails = realCustomEmails;
  await pool.query("DELETE FROM app_settings WHERE key = 'custom_ai'");
  if (savedCustomAi) await pool.query("INSERT INTO app_settings (key, value) VALUES ('custom_ai', $1)", [JSON.stringify(savedCustomAi.value)]);
  for (const email of emails) await pool.query('DELETE FROM trial_claims WHERE email_hash = $1', [trialKey(email)]);
  await pool.query('DELETE FROM client_errors WHERE context LIKE $1', [`${tag}%`]);
  await pool.query('DELETE FROM users WHERE email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admin_audit_log WHERE admin_email LIKE $1', [`${tag}+%`]);
  await pool.query('DELETE FROM admins WHERE email LIKE $1', [`${tag}+%`]);
  await new Promise((r) => server.close(r));
  await pool.end();
});

test('the new pages need an admin token', async () => {
  for (const p of [
    '/questions/summary',
    '/questions/papers',
    '/classes',
    '/classes/summary',
    '/library',
    '/library/summary',
    '/errors',
    '/errors/summary',
    '/custom-ai',
    `/users/${sam.id}/export`,
  ]) {
    assert.equal((await call('GET', `/api/admin${p}`)).status, 401, p);
  }
  // An app account's token is not an admin token.
  assert.equal((await call('GET', '/api/admin/library', undefined, sam.token)).status, 401);
});

describe('questions', () => {
  test('lists papers, sets and bank questions with their owner', async () => {
    const papers = await api(`/questions/papers?q=${encodeURIComponent('Optics midterm')}`);
    assert.equal(papers.status, 200);
    const p = papers.data.items.find((x) => x.owner.id === tia.id);
    assert.equal(p.title, 'Optics midterm');
    assert.equal(p.questions, 2);
    assert.equal(p.marks, 5);
    assert.deepEqual(p.types, { mcq: 1, short: 0, long: 1 });
    assert.ok(papers.data.subjects.includes('Physics'));

    const sets = await api(`/questions/sets?owner=${sam.id}`);
    assert.equal(sets.data.items.length, 1);
    assert.equal(sets.data.items[0].percent, 60); // 3 of 5 marks
    assert.equal(sets.data.items[0].mode, 'ai');

    assert.equal((await api(`/questions/sets?owner=${sam.id}&submitted=no`)).data.items.length, 0);
    const bank = await api(`/questions/bank?owner=${tia.id}&origin=ai&difficulty=3`);
    assert.equal(bank.data.items.length, 1);
    assert.equal(bank.data.items[0].text, 'Unit of force?');
    assert.equal((await api(`/questions/bank?owner=${tia.id}&type=long`)).data.items.length, 0);
  });

  test('summary counts and unknown kinds', async () => {
    const s = await api('/questions/summary');
    assert.equal(s.status, 200);
    for (const k of ['papers', 'papersFinal', 'sets', 'setsSubmitted', 'bank', 'bankAi', 'newWeek']) assert.ok(s.data[k] >= 1, k);
    assert.equal((await api('/questions/quizzes')).status, 404);
    assert.equal((await api(`/questions/papers/${tia.id}/nope`)).status, 404);
  });

  test('a set shows the student answers, marks and the start of its material', async () => {
    const r = await api(`/questions/sets/${sam.id}/s1`);
    assert.equal(r.status, 200);
    assert.equal(r.data.item.items.length, 2);
    assert.deepEqual(r.data.item.answers.i1, { choice: 0 });
    assert.equal(r.data.item.evaluation.i2.feedback, 'Mention the normal.');
    assert.match(r.data.item.sourceExcerpt, /straight lines/);
    const paper = await api(`/questions/papers/${tia.id}/p1`);
    assert.equal(paper.data.item.instructions, 'Answer all questions.');
  });

  test('removing a bank question is audited', async () => {
    const del = await admin('DELETE', `/questions/bank/${tia.id}/b1`, { reason: 'Duplicate' });
    assert.equal(del.status, 200);
    assert.equal((await pool.query('SELECT 1 FROM bank_questions WHERE user_id = $1', [tia.id])).rows.length, 0);
    const a = await lastAudit('bank.delete');
    assert.equal(a.target_id, tia.id);
    assert.equal(a.details.reason, 'Duplicate');
    assert.equal((await admin('DELETE', `/questions/bank/${tia.id}/b1`, {})).status, 404);
  });
});

describe('classes', () => {
  test('list, summary and detail with members, tests and results', async () => {
    const list = await api(`/classes?teacher=${tia.id}`);
    assert.equal(list.status, 200);
    const c = list.data.items[0];
    assert.equal(c.name, 'Physics 9');
    assert.equal(c.members, 2);
    assert.equal(c.exams, 1);
    assert.equal(c.submissions, 1);
    assert.equal((await api(`/classes?q=${c.joinCode}`)).data.items.length, 1);

    const s = await api('/classes/summary');
    assert.ok(s.data.classes >= 1 && s.data.submissions >= 1);

    const d = await api(`/classes/${tia.id}/c1`);
    assert.equal(d.status, 200);
    assert.equal(d.data.members.length, 2);
    assert.equal(d.data.members.find((m) => m.id === sam.id).submitted, 1);
    assert.equal(d.data.exams[0].avgPercent, 75);
    assert.equal(d.data.submissions[0].percent, 75);
    assert.equal((await api(`/classes/${tia.id}/missing`)).status, 404);
  });

  test('a new join code replaces the old one and members stay', async () => {
    const before = (await api(`/classes/${tia.id}/c1`)).data.class.joinCode;
    const r = await admin('POST', `/classes/${tia.id}/c1/join-code`, {});
    assert.equal(r.status, 200);
    assert.notEqual(r.data.joinCode, before);
    assert.equal((await api(`/classes/${tia.id}/c1`)).data.members.length, 2);
    assert.equal((await lastAudit('class.new_code')).details.classId, 'c1');
  });

  test('removing a member is audited; removing a non-member is a 404', async () => {
    const r = await admin('DELETE', `/classes/${tia.id}/c1/members/${ola.id}`);
    assert.equal(r.status, 200);
    assert.equal((await api(`/classes/${tia.id}/c1`)).data.members.length, 1);
    assert.equal((await lastAudit('class.remove_member')).details.student, ola.email);
    assert.equal((await admin('DELETE', `/classes/${tia.id}/c1/members/${ola.id}`)).status, 404);
  });
});

describe('library', () => {
  test('list, summary and an item with its text and scanned pages', async () => {
    const list = await api(`/library?owner=${sam.id}&kind=image`);
    assert.equal(list.status, 200);
    assert.equal(list.data.items.length, 1);
    assert.equal(list.data.items[0].scans, 1);
    assert.equal((await api(`/library?owner=${sam.id}&kind=pdf`)).data.items.length, 0);
    const s = await api('/library/summary');
    assert.ok(s.data.total >= 1 && s.data.scanPages >= 1 && s.data.scanBytes >= PNG.length);

    const d = await api(`/library/${sam.id}/d1`);
    assert.match(d.data.item.excerpt, /Snell's law/);
    assert.deepEqual(d.data.item.scans.map((x) => x.page), [1]);
    const img = await api(`/library/${sam.id}/d1/scans/1`);
    assert.equal(img.status, 200);
    assert.equal(img.headers.get('content-type'), 'image/png');
    assert.ok(PNG.equals(img.data));
    assert.equal((await api(`/library/${sam.id}/d1/scans/2`)).status, 404);
  });

  test('removing an item removes its pages too and is audited', async () => {
    assert.equal((await admin('DELETE', `/library/${sam.id}/d1`, { reason: 'Copyrighted book' })).status, 200);
    assert.equal((await pool.query('SELECT 1 FROM doc_scans WHERE user_id = $1', [sam.id])).rows.length, 0);
    const a = await lastAudit('doc.delete');
    assert.equal(a.details.title, 'Optics notes');
    assert.equal(a.details.reason, 'Copyrighted book');
    assert.equal((await api(`/library/${sam.id}/d1`)).status, 404);
  });
});

describe('app errors', () => {
  const message = `${tag} Null check operator used on a null value`;
  const report = (extra = {}) =>
    call('POST', '/api/client-errors', { message, stack: '#0 main (package:app/main.dart:10)', platform: 'android', appVersion: '1.4.9', context: `${tag} home`, ...extra }, sam.token);

  test('reports with the same message form one open group', async () => {
    assert.equal((await report()).status, 201);
    assert.equal((await report({ platform: 'ios' })).status, 201);
    const list = await api(`/errors?q=${encodeURIComponent(tag)}`);
    assert.equal(list.status, 200);
    assert.equal(list.data.items.length, 1);
    const g = list.data.items[0];
    assert.equal(g.reports, 2);
    assert.equal(g.users, 1);
    assert.equal(g.open, true);
    assert.deepEqual([...g.platforms].sort(), ['android', 'ios']);

    const d = await api(`/errors/${g.key}`);
    assert.equal(d.data.item.latest.length, 2);
    assert.equal(d.data.item.latest[0].user.id, sam.id);
    assert.match(d.data.item.latest[0].stack, /main\.dart/);
    const s = await api('/errors/summary');
    assert.ok(s.data.openGroups >= 1 && s.data.day >= 2);
    assert.equal(s.data.daily.length, 14);
    assert.equal((await api('/errors/not-a-key')).status, 404);
  });

  test('resolve, come back on a new report, delete', async () => {
    const key = (await api(`/errors?q=${encodeURIComponent(tag)}`)).data.items[0].key;
    assert.equal((await admin('PATCH', `/errors/${key}`, { status: 'resolved' })).data.changed, 2);
    assert.equal((await api(`/errors?q=${encodeURIComponent(tag)}`)).data.items.length, 0);
    const resolved = (await api(`/errors?status=resolved&q=${encodeURIComponent(tag)}`)).data.items[0];
    assert.equal(resolved.resolvedBy, adminEmail);
    assert.equal((await lastAudit('error.resolve')).details.reports, 2);
    assert.equal((await admin('PATCH', `/errors/${key}`, { status: 'maybe' })).status, 400);

    await report(); // the same crash again reopens the group
    const open = (await api(`/errors?q=${encodeURIComponent(tag)}`)).data.items[0];
    assert.equal(open.open, true);
    assert.equal(open.openReports, 1);

    assert.equal((await admin('DELETE', `/errors/${key}`)).data.deleted, 3);
    assert.equal((await api(`/errors/${key}`)).status, 404);
    assert.ok(await lastAudit('error.delete'));
  });
});

describe('custom AI access', () => {
  test('granting an email in the panel lets that account use a custom model; revoking stops it', async () => {
    assert.equal((await call('GET', '/api/me/custom-ai', undefined, ola.token)).status, 403);
    const g = await admin('POST', '/custom-ai/access', { email: ola.email.toUpperCase() });
    assert.equal(g.status, 200);
    const row = g.data.granted.find((x) => x.email === ola.email);
    assert.equal(row.account.id, ola.id);
    assert.equal((await lastAudit('custom_ai.grant')).target_id, ola.email);
    assert.equal((await call('GET', '/api/me/custom-ai', undefined, ola.token)).status, 200);

    assert.equal((await admin('POST', '/custom-ai/access', { email: 'not an email' })).status, 400);
    assert.equal((await admin('DELETE', '/custom-ai/access', { email: ola.email })).status, 200);
    assert.equal((await call('GET', '/api/me/custom-ai', undefined, ola.token)).status, 403);
    assert.equal((await admin('DELETE', '/custom-ai/access', { email: ola.email })).status, 404);
  });

  test('saved models are listed without keys and can be switched off or removed', async () => {
    await pool.query(
      `INSERT INTO user_ai_settings (user_id, enabled, base_url, model, api_key_enc) VALUES ($1, true, 'https://api.openai.com/v1', 'gpt-test', 'enc:secret')`,
      [sam.id],
    );
    const view = await api('/custom-ai');
    assert.equal(view.status, 200);
    const m = view.data.models.find((x) => x.userId === sam.id);
    assert.equal(m.model, 'gpt-test');
    assert.equal(m.enabled, true);
    assert.ok(!JSON.stringify(view.data).includes('enc:secret'));
    assert.ok(view.data.admins.includes(adminEmail.toLowerCase()));

    assert.equal((await admin('POST', `/custom-ai/models/${sam.id}/disable`, {})).status, 200);
    assert.equal((await pool.query('SELECT enabled FROM user_ai_settings WHERE user_id = $1', [sam.id])).rows[0].enabled, false);
    assert.equal((await lastAudit('custom_ai.disable')).target_id, sam.id);
    assert.equal((await admin('DELETE', `/custom-ai/models/${sam.id}`)).status, 200);
    assert.equal((await pool.query('SELECT 1 FROM user_ai_settings WHERE user_id = $1', [sam.id])).rows.length, 0);
    assert.equal((await admin('DELETE', `/custom-ai/models/${sam.id}`)).status, 404);
  });
});

describe('accounts', () => {
  test('question sets use their own kind but share the quiz quota', async () => {
    const r = await reserveGeneration(sam.id, { questionCount: 12, kind: 'set', files: [] });
    assert.equal(r.used, 1);
    const kinds = (await pool.query('SELECT kind FROM ai_usage_events WHERE user_id = $1', [sam.id])).rows.map((x) => x.kind);
    assert.deepEqual(kinds, ['set']);
    const user = await api(`/users/${sam.id}`);
    assert.equal(user.data.ai.quizUsed, 1);
    assert.equal(user.data.ai.setsUsed, 1);
    assert.equal(user.data.content.questionSets, 1);
    assert.equal(user.data.content.studySessions, 1);
    const learning = user.data.learning;
    assert.equal(learning.questionSets, 1);
    assert.equal(learning.recentSets[0].percent, 60);
  });

  test('data export: a JSON file with the account data and no secrets, audited', async () => {
    const r = await api(`/users/${sam.id}/export`);
    assert.equal(r.status, 200);
    assert.match(r.headers.get('content-disposition'), /^attachment; filename="studybuddy-data-/);
    const data = r.data;
    assert.equal(data.account.email, sam.email);
    assert.equal(data.questionSets.length, 1);
    assert.equal(data.studySessions.length, 1);
    assert.equal(data.classesJoined.length, 1);
    assert.equal(data.examSubmissions.length, 1);
    assert.equal(data.questionSets[0].user_id, undefined);
    const text = JSON.stringify(data);
    for (const secret of ['password_hash', 'api_key_enc', 'token_hash', 'totp']) assert.ok(!text.includes(secret), secret);
    assert.ok((await lastAudit('user.export_data')).details.items >= 4);
    assert.equal((await api('/users/00000000-0000-0000-0000-000000000000/export')).status, 404);
  });

  test('the dashboard counts the new content and open app errors', async () => {
    const s = await api('/stats');
    for (const k of ['questionSets', 'questionPapers', 'bankQuestions', 'exams', 'examSubmissions', 'studySessions', 'scanPages']) {
      assert.equal(typeof s.data.content[k], 'number', k);
    }
    assert.equal(typeof s.data.system.appErrors.open, 'number');
  });
});
