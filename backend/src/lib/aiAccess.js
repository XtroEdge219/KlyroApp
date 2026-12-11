import { callProvider, explainFailure } from './aiProvider.js';
import { config } from './config.js';
import { query } from './db.js';
import { badRequest, HttpError } from './http.js';
import { cleanBaseUrl, cleanKey, cleanModel, decryptSecret, encryptSecret, presetFor, providerLabel } from './settings.js';

// "Custom AI model": an app account may route its AI requests to its own provider instead of the
// built-in one. Only the authorized admin may: a verified app account whose email is listed in
// CUSTOM_AI_EMAILS, granted in the admin panel (app_settings key `custom_ai`, src/lib/admin/customAi.js)
// or belongs to an active admin-panel admin. Checked in the database on every
// request (never trusted from the client), so revoking an admin takes effect immediately.
// The key is stored encrypted server-side and is never sent back.

/** True when [userId] may see and use the custom AI model settings. */
export async function customAiAllowed(userId) {
  const { rows } = await query(
    `SELECT u.email_verified,
            u.suspended_at,
            lower(u.email) AS email,
            EXISTS (SELECT 1 FROM admins a WHERE lower(a.email) = lower(u.email) AND NOT a.disabled) AS is_admin,
            EXISTS (SELECT 1 FROM app_settings s WHERE s.key = 'custom_ai'
                       AND jsonb_typeof(s.value->'emails') = 'array' AND s.value->'emails' ? lower(u.email)) AS is_granted
       FROM users u WHERE u.id = $1`,
    [userId],
  );
  const u = rows[0];
  if (!u || !u.email_verified || u.suspended_at) return false;
  return u.is_admin || u.is_granted || config.ai.customEmails.includes(u.email);
}

export async function assertCustomAiAllowed(userId) {
  if (await customAiAllowed(userId)) return;
  throw new HttpError(403, 'Custom AI models are only available to the StudyBuddy admin.', 'forbidden');
}

/** What the app may know about its account's abilities. */
export async function capabilitiesOf(userId) {
  return { customAi: await customAiAllowed(userId) };
}

async function readRow(userId) {
  const { rows } = await query('SELECT * FROM user_ai_settings WHERE user_id = $1', [userId]);
  return rows[0] ?? null;
}

const maskKey = (key) => (key ? `••••${key.slice(-4)}` : '');

/** The saved custom model without its key. */
export async function getCustomAiView(userId) {
  const row = await readRow(userId);
  const key = row?.api_key_enc ? decryptSecret(row.api_key_enc) : '';
  return {
    enabled: Boolean(row?.enabled && key),
    baseUrl: row?.base_url ?? '',
    model: row?.model ?? '',
    preset: row?.base_url ? presetFor(row.base_url) : 'custom',
    provider: row?.base_url ? providerLabel(row.base_url) : '',
    keySet: Boolean(key),
    keyHint: maskKey(key),
    updatedAt: row?.updated_at?.toISOString() ?? null,
  };
}

/**
 * The provider to use for [userId]'s AI request, or null for the built-in one.
 * Re-checks the permission so a revoked admin falls back to the built-in model at once.
 */
export async function customProviderFor(userId) {
  const row = await readRow(userId);
  if (!row?.enabled) return null;
  if (!(await customAiAllowed(userId))) return null;
  const apiKey = decryptSecret(row.api_key_enc);
  if (!apiKey || !row.base_url || !row.model) return null;
  return { baseUrl: row.base_url, apiKey, model: row.model, provider: providerLabel(row.base_url) };
}

/**
 * Saves the custom model. `apiKey` is optional when one is already stored (keeps it).
 * `enabled: false` keeps the details but routes back to the built-in AI.
 */
export async function saveCustomAi(userId, body) {
  if (!body || typeof body !== 'object') throw badRequest('Nothing to save.', 'invalid_field');
  const enabled = body.enabled !== false;
  if (body.enabled !== undefined && typeof body.enabled !== 'boolean') {
    throw badRequest('Enabled must be on or off.', 'invalid_field');
  }
  const prev = await readRow(userId);
  if (!enabled && !body.baseUrl && !body.model && !body.apiKey) {
    if (prev) await query('UPDATE user_ai_settings SET enabled = false, updated_at = now() WHERE user_id = $1', [userId]);
    return getCustomAiView(userId);
  }
  const baseUrl = cleanBaseUrl(body.baseUrl);
  const model = cleanModel(body.model);
  let keyEnc = prev?.api_key_enc ?? null;
  if (body.apiKey) keyEnc = encryptSecret(cleanKey(body.apiKey));
  if (!keyEnc || !decryptSecret(keyEnc)) throw badRequest('Enter the API key for this provider.', 'invalid_field');
  await query(
    `INSERT INTO user_ai_settings (user_id, enabled, base_url, model, api_key_enc)
     VALUES ($1, $2, $3, $4, $5)
     ON CONFLICT (user_id) DO UPDATE
       SET enabled = $2, base_url = $3, model = $4, api_key_enc = $5, updated_at = now()`,
    [userId, enabled, baseUrl, model, keyEnc],
  );
  return getCustomAiView(userId);
}

export async function clearCustomAi(userId) {
  await query('DELETE FROM user_ai_settings WHERE user_id = $1', [userId]);
}

/** One tiny request against the candidate (unsaved fields fall back to the saved ones). */
export async function testCustomAi(userId, body = {}) {
  const row = await readRow(userId);
  const baseUrl = body.baseUrl ? cleanBaseUrl(body.baseUrl) : row?.base_url;
  const model = body.model ? cleanModel(body.model) : row?.model;
  const apiKey = body.apiKey ? cleanKey(body.apiKey) : (row?.api_key_enc ? decryptSecret(row.api_key_enc) : '');
  if (!baseUrl || !model) throw badRequest('Enter the base URL and model first.', 'invalid_field');
  if (!apiKey) return { ok: false, message: 'Enter the API key for this provider.', latencyMs: 0 };
  const r = await callProvider(
    { baseUrl, apiKey, timeoutMs: 20_000 },
    { model, messages: [{ role: 'user', content: 'Reply with the single word OK.' }], max_tokens: 32, temperature: 0 },
  );
  const ok = r.status >= 200 && r.status < 300;
  return {
    ok,
    latencyMs: r.latencyMs,
    model,
    provider: providerLabel(baseUrl),
    message: ok ? `Connected to ${providerLabel(baseUrl)} (${model}).` : explainFailure(r, apiKey),
  };
}
