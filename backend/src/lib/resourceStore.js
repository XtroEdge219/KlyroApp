import { assertAssignable, notifyAssigned } from './classroom.js';
import { query } from './db.js';
import { badRequest, notFound } from './http.js';
import { RESOURCES } from './resources.js';
import { assertCanAddDoc, assertCanSaveQuiz } from './subscriptions.js';

export const ID_PATTERN = /^[A-Za-z0-9_.:-]{1,100}$/;

function defaultFor([, , type, opts]) {
  if (opts.nullable) return null;
  switch (type) {
    case 'text': return '';
    case 'int': return opts.default ?? opts.min ?? 0;
    case 'bool': return false;
    case 'enum': return opts.values[0];
    case 'json': return opts.array ? [] : {};
    default: return null; // ts → server clock
  }
}

/** Validates one body value against its field spec; returns the DB parameter. */
function coerce(field, raw) {
  const [key, , type, opts] = field;
  if (raw === undefined || (raw === null && !opts.nullable)) {
    if (opts.required) throw badRequest(`${key} is required.`, 'invalid_field');
    raw = defaultFor(field);
  }
  if (raw === null) return null;
  const bad = (why) => badRequest(`${key} ${why}.`, 'invalid_field');
  const value = coerceType(type, opts, raw, bad);
  // Field-specific rule on top of the type check (returns a reason, or null when fine).
  const why = opts.check?.(raw);
  if (why) throw bad(why);
  return value;
}

function coerceType(type, opts, raw, bad) {
  switch (type) {
    case 'text':
      if (typeof raw !== 'string') throw bad('must be text');
      if (opts.required && !raw.trim()) throw bad('is required');
      if (raw.length > opts.max) throw bad('is too long');
      if (opts.pattern && !opts.pattern.test(raw)) throw bad('has the wrong format');
      return raw;
    case 'int':
      if (!Number.isInteger(raw)) throw bad('must be a whole number');
      if (raw < opts.min || raw > opts.max) throw bad(`must be between ${opts.min} and ${opts.max}`);
      return raw;
    case 'bool':
      if (typeof raw !== 'boolean') throw bad('must be true or false');
      return raw;
    case 'enum':
      if (!opts.values.includes(raw)) throw bad(`must be one of ${opts.values.join(', ')}`);
      return raw;
    case 'json':
      if (opts.array ? !Array.isArray(raw) : typeof raw !== 'object' || Array.isArray(raw)) throw bad('has the wrong shape');
      if (opts.maxBytes && JSON.stringify(raw).length > opts.maxBytes) throw bad('is too large');
      return JSON.stringify(raw);
    case 'ts': {
      const d = new Date(raw);
      if (typeof raw !== 'string' || Number.isNaN(d.getTime())) throw bad('must be an ISO date');
      return d.toISOString();
    }
    default:
      throw new Error(`Unknown field type ${type}`);
  }
}

export function serialize(def, row) {
  const out = { id: row.id };
  for (const [key, column, type] of def.fields) {
    const v = row[column];
    out[key] = type === 'ts' && v ? v.toISOString() : v;
  }
  return out;
}

export async function listAll(def, userId) {
  const { rows } = await query(
    `SELECT * FROM ${def.table} WHERE user_id = $1 ORDER BY ${def.order}`,
    [userId],
  );
  return rows.map((r) => serialize(def, r));
}

const writable = (def) => def.fields.filter((f) => !f[3].readonly);

function buildUpsertSql(def) {
  const cols = ['user_id', 'id', ...writable(def).map((f) => f[1])];
  const params = cols.map((c, i) => {
    const field = writable(def).find((f) => f[1] === c);
    if (!field) return `$${i + 1}`;
    if (field[2] === 'json') return `$${i + 1}::jsonb`;
    if (field[2] === 'ts') {
      // Nullable timestamps (e.g. a due date) stay null; the rest default to now.
      return field[3].nullable ? `$${i + 1}::timestamptz` : `COALESCE($${i + 1}::timestamptz, now())`;
    }
    return `$${i + 1}`;
  });
  const updates = writable(def)
    .filter((f) => !f[3].immutable)
    .map((f) => `${f[1]} = EXCLUDED.${f[1]}`);
  const conflict = updates.length
    ? `DO UPDATE SET ${updates.join(', ')}`
    : 'DO NOTHING';
  return `INSERT INTO ${def.table} (${cols.join(', ')}) VALUES (${params.join(', ')})
          ON CONFLICT (user_id, id) ${conflict} RETURNING *`;
}

/** Creates or updates one record of resource [name] for [userId]; returns the serialized record. */
export async function upsertResource(name, userId, id, body) {
  const def = RESOURCES[name];
  if (!ID_PATTERN.test(id)) throw badRequest('Invalid id.', 'invalid_id');
  if (typeof body !== 'object' || body === null || Array.isArray(body)) {
    throw badRequest('Body must be a JSON object.', 'bad_json');
  }
  // Saved quizzes are capped per plan; editing an existing one is always allowed.
  if (name === 'quizzes') await assertCanSaveQuiz(userId, id);
  if (name === 'docs') await assertCanAddDoc(userId, id);
  // Handing an exam to a class: it must be complete, and students get told once.
  let newlyAssigned = false;
  if (name === 'exams' && body.assigned === true) {
    await assertAssignable(userId, body);
    const prev = await query('SELECT assigned FROM exams WHERE user_id = $1 AND id = $2', [userId, id]);
    newlyAssigned = !prev.rows[0]?.assigned;
  }
  const values = [userId, id, ...writable(def).map((f) => coerce(f, body[f[0]]))];
  const { rows } = await query(upsertSqlFor(name, def), values);
  if (newlyAssigned && rows[0]) await notifyAssigned(userId, rows[0]);
  // DO NOTHING (no mutable columns) returns no row on conflict.
  if (!rows[0]) {
    const existing = await query(`SELECT * FROM ${def.table} WHERE user_id = $1 AND id = $2`, [userId, id]);
    return serialize(def, existing.rows[0]);
  }
  return serialize(def, rows[0]);
}

const sqlCache = new Map();
const upsertSqlFor = (name, def) => {
  if (!sqlCache.has(name)) sqlCache.set(name, buildUpsertSql(def));
  return sqlCache.get(name);
};

export async function deleteResource(name, userId, id) {
  const def = RESOURCES[name];
  const { rowCount } = await query(`DELETE FROM ${def.table} WHERE user_id = $1 AND id = $2`, [userId, id]);
  if (name === 'docs') {
    await query('DELETE FROM chat_messages WHERE user_id = $1 AND doc_id = $2', [userId, id]);
  }
  if (!rowCount) throw notFound();
}
