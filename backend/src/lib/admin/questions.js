import { query, tx } from '../db.js';
import { badRequest, notFound } from '../http.js';
import { audit } from './auth.js';
import { containsPattern, pageOf, pageParams, uuidParam } from './common.js';
import { setPercentSql } from './people.js';

// The panel's Questions page: teachers' question papers and question bank, and students' question sets.
// Read-only apart from removing an item (moderation), which is audited. The app keeps its own copy until it
// next loads the account, so a removed item can come back only if its owner edits it again.

const OWNER = 'u.id AS owner_id, u.email AS owner_email, u.name AS owner_name';
const owner = (r) => ({ id: r.owner_id, email: r.owner_email, name: r.owner_name });
const items = (v) => (Array.isArray(v) ? v : []);

/** Marks of every question in a paper/set `items` array (a missing or odd value counts 1, like the app). */
const totalMarks = (list) => items(list).reduce((n, q) => n + (Number.isInteger(q?.marks) && q.marks > 0 ? q.marks : 1), 0);
const typeCounts = (list) => {
  const out = { mcq: 0, short: 0, long: 0 };
  for (const q of items(list)) if (Object.hasOwn(out, q?.type)) out[q.type] += 1;
  return out;
};

const KINDS = {
  papers: {
    table: 'question_papers',
    label: 'Question paper',
    action: 'paper.delete',
    search: ['x.title', 'x.subject', 'x.chapter', 'x.school_name'],
    filters: (q, add) => {
      if (q.status === 'draft' || q.status === 'final') add('x.status = ?', q.status);
    },
    columns: 'x.id, x.title, x.subject, x.grade, x.chapter, x.status, x.duration_minutes, x.items, x.created_at',
    row: (r) => ({
      id: r.id,
      title: r.title,
      subject: r.subject,
      grade: r.grade,
      chapter: r.chapter,
      status: r.status,
      durationMinutes: r.duration_minutes,
      questions: items(r.items).length,
      marks: totalMarks(r.items),
      types: typeCounts(r.items),
      at: r.created_at.toISOString(),
    }),
    detail: (r) => ({ schoolName: r.school_name, instructions: r.instructions, items: items(r.items) }),
  },
  sets: {
    table: 'question_sets',
    label: 'Question set',
    action: 'qset.delete',
    search: ['x.title', 'x.subject'],
    filters: (q, add, where) => {
      if (['none', 'ai', 'manual'].includes(q.mode)) add('x.mode = ?', q.mode);
      if (q.submitted === 'yes') where.push('x.submitted_at IS NOT NULL');
      else if (q.submitted === 'no') where.push('x.submitted_at IS NULL');
    },
    columns: `x.id, x.title, x.subject, x.mode, x.items, x.source_names, x.submitted_at, x.created_at, ${setPercentSql('x')} AS percent`,
    row: (r) => ({
      id: r.id,
      title: r.title,
      subject: r.subject,
      mode: r.mode,
      questions: items(r.items).length,
      types: typeCounts(r.items),
      sources: items(r.source_names).filter((s) => typeof s === 'string'),
      percent: r.percent,
      submittedAt: r.submitted_at?.toISOString() ?? null,
      at: r.created_at.toISOString(),
    }),
    detail: (r) => ({
      items: items(r.items),
      answers: r.student_answers && typeof r.student_answers === 'object' ? r.student_answers : {},
      evaluation: r.evaluation && typeof r.evaluation === 'object' ? r.evaluation : {},
      sourceLength: r.source_text.length,
      sourceExcerpt: r.source_text.slice(0, 3000),
    }),
  },
  bank: {
    table: 'bank_questions',
    label: 'Bank question',
    action: 'bank.delete',
    search: ['x.text', 'x.subject', 'x.chapter', 'x.topic'],
    filters: (q, add) => {
      if (['mcq', 'short', 'long'].includes(q.type)) add('x.type = ?', q.type);
      if (q.origin === 'ai' || q.origin === 'manual') add('x.origin = ?', q.origin);
      if (['1', '2', '3'].includes(q.difficulty)) add('x.difficulty = ?::int', q.difficulty);
    },
    columns: 'x.*',
    row: (r) => ({
      id: r.id,
      type: r.type,
      text: r.text,
      options: items(r.options),
      correct: r.correct,
      answer: r.answer,
      explanation: r.explanation,
      subject: r.subject,
      chapter: r.chapter,
      topic: r.topic,
      difficulty: r.difficulty,
      marks: r.marks,
      origin: r.origin,
      at: r.created_at.toISOString(),
    }),
    detail: () => ({}),
  },
};

function kindOf(name) {
  if (!Object.hasOwn(KINDS, name)) throw notFound();
  return KINDS[name];
}

/** Client-made ids are short strings; anything else cannot exist. */
function itemId(value) {
  const id = String(value ?? '');
  if (!id || id.length > 200) throw notFound();
  return id;
}

// GET /api/admin/questions/:kind?q=&subject=&owner=<userId>&page= (+ status | mode, submitted | type, origin, difficulty)
export async function listQuestions(req) {
  const kind = kindOf(req.params.kind);
  const where = [];
  const params = [];
  const add = (sql, value) => {
    params.push(value);
    where.push(sql.replaceAll('?', `$${params.length}`));
  };
  const q = req.query;
  if (typeof q.q === 'string' && q.q.trim()) {
    params.push(containsPattern(q.q));
    const p = `$${params.length}`;
    where.push(`(${[...kind.search, 'u.email', 'u.name'].map((c) => `${c} ILIKE ${p}`).join(' OR ')})`);
  }
  if (typeof q.subject === 'string' && q.subject.trim()) add('lower(x.subject) = lower(?)', q.subject.trim());
  if (q.owner) add('x.user_id = ?', uuidParam(q.owner));
  kind.filters(q, add, where);
  const paging = pageParams(q, { def: 20 });
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT ${kind.columns}, ${OWNER}, count(*) OVER ()::int AS total
       FROM ${kind.table} x JOIN users u ON u.id = x.user_id
      ${where.length ? `WHERE ${where.join(' AND ')}` : ''}
      ORDER BY x.created_at DESC, x.id
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  const subjects = await query(
    `SELECT subject, count(*)::int AS n FROM ${kind.table} WHERE subject <> '' GROUP BY subject ORDER BY n DESC, subject LIMIT 40`,
  );
  return {
    ...pageOf(rows.map((r) => ({ ...kind.row(r), owner: owner(r) })), rows[0]?.total ?? 0, paging),
    subjects: subjects.rows.map((r) => r.subject),
  };
}

// GET /api/admin/questions/summary — headline counts for the three tabs.
export async function questionsSummary() {
  const { rows } = await query(
    `SELECT (SELECT count(*)::int FROM question_papers) AS papers,
            (SELECT count(*)::int FROM question_papers WHERE status = 'final') AS "papersFinal",
            (SELECT count(DISTINCT user_id)::int FROM question_papers) AS "paperTeachers",
            (SELECT count(*)::int FROM question_sets) AS sets,
            (SELECT count(*)::int FROM question_sets WHERE submitted_at IS NOT NULL) AS "setsSubmitted",
            (SELECT count(*)::int FROM question_sets WHERE mode = 'ai') AS "setsAiChecked",
            (SELECT count(DISTINCT user_id)::int FROM question_sets) AS "setStudents",
            (SELECT count(*)::int FROM bank_questions) AS bank,
            (SELECT count(*)::int FROM bank_questions WHERE origin = 'ai') AS "bankAi",
            (SELECT count(DISTINCT user_id)::int FROM bank_questions) AS "bankTeachers",
            (SELECT count(*)::int FROM question_papers WHERE created_at >= now() - interval '7 days')
              + (SELECT count(*)::int FROM question_sets WHERE created_at >= now() - interval '7 days') AS "newWeek"`,
  );
  return rows[0];
}

async function loadItem(db, kind, req, lock = false) {
  const userId = uuidParam(req.params.userId);
  const { rows } = await db.query(
    `SELECT x.*, ${kind === KINDS.sets ? `${setPercentSql('x')} AS percent, ` : ''}${OWNER} FROM ${kind.table} x JOIN users u ON u.id = x.user_id
      WHERE x.user_id = $1 AND x.id = $2 ${lock ? 'FOR UPDATE OF x' : ''}`,
    [userId, itemId(req.params.id)],
  );
  if (!rows[0]) throw notFound(`No such ${kind.label.toLowerCase()}.`);
  return rows[0];
}

// GET /api/admin/questions/:kind/:userId/:id — one item with all its questions.
export async function getQuestionItem(req) {
  const kind = kindOf(req.params.kind);
  const r = await loadItem({ query }, kind, req);
  return { item: { ...kind.row(r), ...kind.detail(r), owner: owner(r) } };
}

// DELETE /api/admin/questions/:kind/:userId/:id — { reason? }. Removes it from the owner's account.
export async function deleteQuestionItem(req) {
  const kind = kindOf(req.params.kind);
  const reason = typeof req.body?.reason === 'string' ? req.body.reason.trim() : '';
  if (reason.length > 300) throw badRequest('Reason is too long (300 characters max).', 'invalid_field');
  await tx(async (db) => {
    const r = await loadItem(db, kind, req, true);
    await db.query(`DELETE FROM ${kind.table} WHERE user_id = $1 AND id = $2`, [r.user_id, r.id]);
    const title = kind === KINDS.bank ? r.text.slice(0, 80) : r.title;
    await audit(req, kind.action, { type: 'user', id: r.user_id, label: r.owner_email, details: { title, id: r.id, reason } }, db);
  });
  return { ok: true };
}
