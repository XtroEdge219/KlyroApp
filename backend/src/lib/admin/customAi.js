import { config } from '../config.js';
import { query, tx } from '../db.js';
import { badRequest, cleanEmail, notFound } from '../http.js';
import { providerLabel } from '../settings.js';
import { audit } from './auth.js';
import { uuidParam } from './common.js';

// Who may use a "Custom AI model" in the app (src/lib/aiAccess.js), managed from Settings in the panel.
// Three sources: CUSTOM_AI_EMAILS (env, read-only here), active panel admins (automatic) and the emails granted
// here, stored in app_settings key `custom_ai` as { emails: [...] }. Saved models are listed without their keys;
// an admin can switch one off or delete it. Every change is audited.

const MAX_EMAILS = 50;

async function grantedEmails(db = { query }) {
  const { rows } = await db.query("SELECT value, updated_at, updated_by FROM app_settings WHERE key = 'custom_ai'");
  const list = rows[0]?.value?.emails;
  return {
    emails: Array.isArray(list) ? list.filter((e) => typeof e === 'string') : [],
    updatedAt: rows[0]?.updated_at?.toISOString() ?? null,
    updatedBy: rows[0]?.updated_by ?? '',
  };
}

async function saveEmails(db, emails, adminEmail) {
  await db.query(
    `INSERT INTO app_settings (key, value, updated_at, updated_by) VALUES ('custom_ai', $1, now(), $2)
     ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now(), updated_by = EXCLUDED.updated_by`,
    [JSON.stringify({ emails }), adminEmail],
  );
}

// GET /api/admin/custom-ai — the three access lists, which of those emails have an app account, and saved models.
export async function getCustomAiAccess() {
  const granted = await grantedEmails();
  const env = config.ai.customEmails;
  const [admins, accounts, models] = await Promise.all([
    query('SELECT lower(email) AS email FROM admins WHERE NOT disabled ORDER BY lower(email)'),
    query(
      `SELECT id, lower(email) AS email, name, role, email_verified, suspended_at IS NOT NULL AS suspended
         FROM users WHERE lower(email) = ANY($1::text[])`,
      [[...new Set([...granted.emails, ...env])]],
    ),
    query(
      `SELECT s.user_id, s.enabled, s.base_url, s.model, s.updated_at, u.email, u.name
         FROM user_ai_settings s JOIN users u ON u.id = s.user_id ORDER BY s.updated_at DESC LIMIT 100`,
    ),
  ]);
  const byEmail = new Map(accounts.rows.map((a) => [a.email, a]));
  const person = (email, source) => {
    const a = byEmail.get(email);
    return {
      email,
      source,
      account: a ? { id: a.id, name: a.name, role: a.role, verified: a.email_verified, suspended: a.suspended } : null,
    };
  };
  return {
    granted: granted.emails.map((e) => person(e, 'panel')),
    env: env.map((e) => person(e, 'env')),
    admins: admins.rows.map((r) => r.email),
    updatedAt: granted.updatedAt,
    updatedBy: granted.updatedBy,
    models: models.rows.map((m) => ({
      userId: m.user_id,
      email: m.email,
      name: m.name,
      enabled: m.enabled,
      provider: providerLabel(m.base_url),
      baseUrl: m.base_url,
      model: m.model,
      updatedAt: m.updated_at.toISOString(),
    })),
  };
}

// POST /api/admin/custom-ai/access — { email }
export async function grantCustomAi(req) {
  const email = cleanEmail(req.body?.email);
  await tx(async (db) => {
    const { emails } = await grantedEmails(db);
    if (emails.includes(email)) return;
    if (emails.length >= MAX_EMAILS) throw badRequest(`Up to ${MAX_EMAILS} people can have access.`, 'too_many');
    await saveEmails(db, [...emails, email], req.admin.email);
    await audit(req, 'custom_ai.grant', { type: 'custom_ai', id: email, label: email }, db);
  });
  return getCustomAiAccess();
}

// DELETE /api/admin/custom-ai/access — { email }. Their saved model stays but is no longer used.
export async function revokeCustomAi(req) {
  const email = cleanEmail(req.body?.email);
  await tx(async (db) => {
    const { emails } = await grantedEmails(db);
    if (!emails.includes(email)) throw notFound('That email was not granted here.');
    await saveEmails(db, emails.filter((e) => e !== email), req.admin.email);
    await audit(req, 'custom_ai.revoke', { type: 'custom_ai', id: email, label: email }, db);
  });
  return getCustomAiAccess();
}

async function loadModel(db, userId) {
  const { rows } = await db.query(
    'SELECT s.user_id, s.enabled, s.model, u.email FROM user_ai_settings s JOIN users u ON u.id = s.user_id WHERE s.user_id = $1',
    [uuidParam(userId)],
  );
  if (!rows[0]) throw notFound('No saved model for this account.');
  return rows[0];
}

// POST /api/admin/custom-ai/models/:userId/disable — routes that account back to the built-in AI, keeps the details.
export async function disableCustomModel(req) {
  await tx(async (db) => {
    const m = await loadModel(db, req.params.userId);
    if (!m.enabled) return;
    await db.query('UPDATE user_ai_settings SET enabled = false, updated_at = now() WHERE user_id = $1', [m.user_id]);
    await audit(req, 'custom_ai.disable', { type: 'user', id: m.user_id, label: m.email, details: { model: m.model } }, db);
  });
  return getCustomAiAccess();
}

// DELETE /api/admin/custom-ai/models/:userId — deletes the saved model and its encrypted key.
export async function deleteCustomModel(req) {
  await tx(async (db) => {
    const m = await loadModel(db, req.params.userId);
    await db.query('DELETE FROM user_ai_settings WHERE user_id = $1', [m.user_id]);
    await audit(req, 'custom_ai.remove', { type: 'user', id: m.user_id, label: m.email, details: { model: m.model } }, db);
  });
  return getCustomAiAccess();
}
