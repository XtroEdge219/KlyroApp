import { query } from './db.js';
import { badRequest, cleanText, HttpError } from './http.js';

const ROLES = ['student', 'teacher'];
const APPEARANCE = ['system', 'light', 'dark'];
const BOOL_SETTINGS = [
  'pushNotifications',
  'studyReminders',
  'groundedAnswersOnly',
  'haptics',
  'offlineNotes',
  'cameraPermission',
  'micPermission',
  'notificationPermission',
  'autoPracticeQuiz',
];

export function publicUser(row) {
  return {
    id: row.id,
    email: row.email,
    name: row.name,
    role: row.role,
    affiliation: row.affiliation,
    institution: row.institution,
    subjects: row.subjects,
    studyGoal: row.study_goal,
    dailyGoalMinutes: row.daily_goal_minutes ?? 0,
    settings: row.settings,
    emailVerified: row.email_verified,
    hasPassword: Boolean(row.password_hash),
    googleLinked: Boolean(row.google_sub),
    appleLinked: Boolean(row.apple_sub),
    avatarUpdatedAt: row.avatar_updated_at?.toISOString() ?? null,
    createdAt: row.created_at.toISOString(),
  };
}

export async function findByEmail(email) {
  const { rows } = await query('SELECT * FROM users WHERE lower(email) = $1', [email]);
  return rows[0] ?? null;
}

export async function findByGoogleSub(sub) {
  const { rows } = await query('SELECT * FROM users WHERE google_sub = $1', [sub]);
  return rows[0] ?? null;
}

export async function findByAppleSub(sub) {
  const { rows } = await query('SELECT * FROM users WHERE apple_sub = $1', [sub]);
  return rows[0] ?? null;
}

export async function findById(id) {
  const { rows } = await query('SELECT * FROM users WHERE id = $1', [id]);
  return rows[0] ?? null;
}

export function cleanRole(value) {
  if (!ROLES.includes(value)) throw badRequest('Role must be student or teacher.', 'invalid_field');
  return value;
}

function cleanSubjects(value) {
  if (!Array.isArray(value) || value.length > 30) {
    throw badRequest('Subjects must be a list.', 'invalid_field');
  }
  // Whitespace collapsed, and one entry per name regardless of case.
  const seen = new Set();
  const out = [];
  for (const s of value) {
    const name = cleanText(s, 'Subject', { max: 80 }).replace(/\s+/g, ' ');
    const key = name.toLowerCase();
    if (!name || seen.has(key)) continue;
    seen.add(key);
    out.push(name);
  }
  return out;
}

/** Keeps only known keys with the right types. */
export function cleanSettings(value) {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    throw badRequest('Settings must be an object.', 'invalid_field');
  }
  const out = {};
  if (value.appearance !== undefined) {
    if (!APPEARANCE.includes(value.appearance)) {
      throw badRequest('Unknown appearance mode.', 'invalid_field');
    }
    out.appearance = value.appearance;
  }
  for (const key of BOOL_SETTINGS) {
    if (value[key] === undefined) continue;
    if (typeof value[key] !== 'boolean') throw badRequest(`${key} must be true or false.`, 'invalid_field');
    out[key] = value[key];
  }
  if (value.reminderMinutes !== undefined) {
    const m = value.reminderMinutes;
    if (!Number.isInteger(m) || m < 0 || m > 1439) {
      throw badRequest('reminderMinutes must be a whole number from 0 to 1439.', 'invalid_field');
    }
    out.reminderMinutes = m;
  }
  return out;
}

/** Applies a partial profile update from a request body. Returns the new row. */
export async function updateProfile(userId, body, currentRole) {
  const sets = [];
  const values = [userId];
  const set = (column, value, cast = '') => {
    values.push(value);
    sets.push(`${column} = $${values.length}${cast}`);
  };

  if (body.name !== undefined) set('name', cleanText(body.name, 'Name', { max: 120, required: true }));
  if (body.role !== undefined) {
    // The account type is chosen at sign-up and fixed: it decides which data the
    // account may create and see, so it can't be self-assigned later.
    if (cleanRole(body.role) !== currentRole) {
      throw new HttpError(403, 'Your account type can’t be changed.', 'role_locked');
    }
  }
  if (body.affiliation !== undefined) set('affiliation', cleanText(body.affiliation, 'Affiliation', { max: 160 }));
  if (body.institution !== undefined) set('institution', cleanText(body.institution, 'Institution', { max: 160 }));
  if (body.studyGoal !== undefined) set('study_goal', cleanText(body.studyGoal, 'Study goal', { max: 160 }));
  if (body.dailyGoalMinutes !== undefined) {
    const m = body.dailyGoalMinutes;
    if (!Number.isInteger(m) || m < 0 || m > 720) {
      throw badRequest('Daily goal must be a whole number of minutes from 0 to 720.', 'invalid_field');
    }
    set('daily_goal_minutes', m);
  }
  if (body.subjects !== undefined) set('subjects', JSON.stringify(cleanSubjects(body.subjects)), '::jsonb');
  if (body.settings !== undefined) {
    // Merge so a client sending one toggle never wipes the rest.
    values.push(JSON.stringify(cleanSettings(body.settings)));
    sets.push(`settings = settings || $${values.length}::jsonb`);
  }
  if (sets.length === 0) return findById(userId);

  const { rows } = await query(
    `UPDATE users SET ${sets.join(', ')}, updated_at = now() WHERE id = $1 RETURNING *`,
    values,
  );
  return rows[0] ?? null;
}
