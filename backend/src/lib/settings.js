import crypto from 'node:crypto';
import { config } from './config.js';
import { query } from './db.js';
import { badRequest } from './http.js';
import { callProvider, explainFailure } from './aiProvider.js';

// Settings the admin panel can change while the server runs. The environment (.env) is the
// default; whatever is saved here overrides it field by field, and "Reset" returns to the .env.
// The provider API key is stored encrypted (AES-256-GCM) and is never sent back to any client.

// ───────── Secret encryption ─────────

function secretKey() {
  const material = config.settingsKey || config.jwtSecret;
  return crypto.createHash('sha256').update(`studybuddy.settings.v1:${material}`).digest();
}

export function encryptSecret(plain) {
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', secretKey(), iv);
  const body = Buffer.concat([cipher.update(String(plain), 'utf8'), cipher.final()]);
  return ['v1', iv.toString('base64url'), cipher.getAuthTag().toString('base64url'), body.toString('base64url')].join(':');
}

/** The plain secret, or '' when the value is missing or can't be decrypted (e.g. key rotated). */
export function decryptSecret(blob) {
  try {
    const [v, iv, tag, body] = String(blob ?? '').split(':');
    if (v !== 'v1' || !iv || !tag || !body) return '';
    const d = crypto.createDecipheriv('aes-256-gcm', secretKey(), Buffer.from(iv, 'base64url'));
    d.setAuthTag(Buffer.from(tag, 'base64url'));
    return Buffer.concat([d.update(Buffer.from(body, 'base64url')), d.final()]).toString('utf8');
  } catch {
    return '';
  }
}

// ───────── AI provider presets ─────────

export const AI_PRESETS = [
  { id: 'gemini', label: 'Google Gemini', baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai', model: 'gemini-2.5-flash', hint: 'Key from Google AI Studio.' },
  { id: 'openai', label: 'OpenAI', baseUrl: 'https://api.openai.com/v1', model: 'gpt-4o-mini', hint: 'Key from platform.openai.com.' },
  { id: 'openrouter', label: 'OpenRouter', baseUrl: 'https://openrouter.ai/api/v1', model: 'google/gemini-2.5-flash', hint: 'One key, many models.' },
  { id: 'groq', label: 'Groq', baseUrl: 'https://api.groq.com/openai/v1', model: 'llama-3.3-70b-versatile', hint: 'Fast open models. No image support on most models.' },
  { id: 'xtroedge', label: 'XtroEdge AI', baseUrl: 'https://api-code.xtroedge.com/api/v1', model: 'pro', hint: 'Key (xek_…) from XtroEdge. Supports photos.' },
  { id: 'custom', label: 'Custom (OpenAI-compatible)', baseUrl: '', model: '', hint: 'Any server that speaks the OpenAI chat-completions API.' },
];

/** A human label for the provider behind [baseUrl]. */
export function providerLabel(baseUrl) {
  let host = '';
  try {
    host = new URL(baseUrl).hostname;
  } catch {
    return 'Custom';
  }
  const hit = AI_PRESETS.find((p) => p.baseUrl && new URL(p.baseUrl).hostname === host);
  if (hit) return hit.label;
  if (host === 'localhost' || host === '127.0.0.1' || host === '::1') return 'Local server';
  return host;
}

export const presetFor = (baseUrl) => AI_PRESETS.find((p) => p.baseUrl && p.baseUrl === String(baseUrl).replace(/\/+$/, ''))?.id ?? 'custom';

// ───────── Validation ─────────

const LIMITS = {
  perMinute: [1, 600],
  maxOutputTokens: [64, 32_000],
  timeoutSeconds: [10, 300],
};
const TEMPERATURE_RANGE = [0, 1];
// Free-text fields: empty clears the override.
const TEXT_LIMITS = { instructions: 1000, offMessage: 200 };
const TEXT_LABELS = { instructions: 'Tutor instructions', offMessage: 'Off message' };
const STORED_KEYS = ['enabled', 'baseUrl', 'model', 'perMinute', 'maxOutputTokens', 'timeoutSeconds', 'maxTemperature', 'instructions', 'offMessage'];

function intIn(value, label, [min, max]) {
  const n = Number(value);
  if (!Number.isInteger(n) || n < min || n > max) {
    throw badRequest(`${label} must be a whole number from ${min} to ${max}.`, 'invalid_field');
  }
  return n;
}

export function cleanBaseUrl(value) {
  const raw = typeof value === 'string' ? value.trim().replace(/\/+$/, '') : '';
  let url;
  try {
    url = new URL(raw);
  } catch {
    throw badRequest('Base URL must be a full web address, e.g. https://api.openai.com/v1.', 'invalid_field');
  }
  const local = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
  if (url.protocol !== 'https:' && !(url.protocol === 'http:' && local && !config.isProd)) {
    throw badRequest('Base URL must start with https:// (http:// is only allowed for localhost during development).', 'invalid_field');
  }
  if (url.username || url.password || url.search || url.hash) {
    throw badRequest('Base URL must not contain a login, query string or fragment.', 'invalid_field');
  }
  if (raw.length > 300) throw badRequest('Base URL is too long.', 'invalid_field');
  return raw;
}

export function cleanModel(value) {
  const model = typeof value === 'string' ? value.trim() : '';
  if (!model || model.length > 120 || !/^[\w.:/@+-]+$/.test(model)) {
    throw badRequest('Model name looks wrong (letters, digits and . : / @ + - _ only).', 'invalid_field');
  }
  return model;
}

export function cleanKey(value) {
  const key = typeof value === 'string' ? value.trim() : '';
  if (key.length < 8 || key.length > 400 || /\s/.test(key)) {
    throw badRequest('That API key doesn’t look right.', 'invalid_field');
  }
  return key;
}

// ───────── Stored AI settings ─────────

const CACHE_MS = 15_000;
let cache = null; // { at, stored }

async function readStored() {
  if (cache && Date.now() - cache.at < CACHE_MS) return cache.stored;
  const { rows } = await query("SELECT value, updated_at, updated_by FROM app_settings WHERE key = 'ai'");
  const stored = rows[0] ? { ...rows[0].value, updatedAt: rows[0].updated_at, updatedBy: rows[0].updated_by } : null;
  cache = { at: Date.now(), stored };
  return stored;
}

export const clearSettingsCache = () => {
  cache = null;
};

const envAi = () => ({
  enabled: true,
  baseUrl: config.ai.baseUrl,
  apiKey: config.ai.apiKey,
  model: config.ai.model,
  perMinute: config.ai.perMinute,
  maxOutputTokens: config.ai.maxOutputTokens,
  timeoutSeconds: config.ai.timeoutSeconds,
  maxTemperature: 1,
  instructions: '',
  offMessage: '',
});

/**
 * The AI settings in effect right now: panel overrides on top of the .env defaults.
 * `sources` says per field where the value came from ('panel' | 'env').
 */
export async function getAiConfig() {
  const base = envAi();
  const stored = config.ai.ignoreStored ? null : await readStored().catch((e) => {
    console.error('[settings] could not read stored AI settings:', e.message);
    return null;
  });
  const out = { ...base };
  const sources = Object.fromEntries(Object.keys(base).map((k) => [k, 'env']));
  if (stored) {
    for (const k of STORED_KEYS) {
      if (stored[k] !== undefined && stored[k] !== null) {
        out[k] = stored[k];
        sources[k] = 'panel';
      }
    }
    const key = stored.apiKeyEnc ? decryptSecret(stored.apiKeyEnc) : '';
    if (key) {
      out.apiKey = key;
      sources.apiKey = 'panel';
    }
  }
  out.provider = providerLabel(out.baseUrl);
  out.sources = sources;
  out.updatedAt = stored?.updatedAt ?? null;
  out.updatedBy = stored?.updatedBy ?? '';
  out.keyUnreadable = Boolean(stored?.apiKeyEnc) && sources.apiKey !== 'panel';
  out.ready = Boolean(out.enabled && out.apiKey);
  return out;
}

const maskKey = (key) => (key ? `••••${key.slice(-4)}` : '');

/** What the admin panel may see: everything except the key itself. */
export async function getAiSettingsView() {
  const c = await getAiConfig();
  return {
    enabled: c.enabled,
    provider: c.provider,
    preset: presetFor(c.baseUrl),
    baseUrl: c.baseUrl,
    model: c.model,
    perMinute: c.perMinute,
    maxOutputTokens: c.maxOutputTokens,
    timeoutSeconds: c.timeoutSeconds,
    maxTemperature: c.maxTemperature,
    instructions: c.instructions,
    offMessage: c.offMessage,
    keySet: Boolean(c.apiKey),
    keyHint: maskKey(c.apiKey),
    keyUnreadable: c.keyUnreadable,
    ready: c.ready,
    sources: c.sources,
    updatedAt: c.updatedAt,
    updatedBy: c.updatedBy,
    presets: AI_PRESETS,
    limits: { ...LIMITS, maxTemperature: TEMPERATURE_RANGE, instructions: TEXT_LIMITS.instructions, offMessage: TEXT_LIMITS.offMessage },
  };
}

/**
 * Applies a partial update from the panel. Only the fields present are changed.
 * `apiKey` replaces the key, `clearKey: true` drops the saved one (back to the .env key).
 * Returns the names of the fields that changed (never their values).
 */
export async function saveAiSettings(patch, adminEmail) {
  if (!patch || typeof patch !== 'object') throw badRequest('Nothing to save.', 'invalid_field');
  const { rows } = await query("SELECT value FROM app_settings WHERE key = 'ai'");
  const next = { ...(rows[0]?.value ?? {}) };
  const before = await getAiConfig();
  const changed = [];

  if (patch.enabled !== undefined) {
    if (typeof patch.enabled !== 'boolean') throw badRequest('Enabled must be on or off.', 'invalid_field');
    next.enabled = patch.enabled;
  }
  if (patch.baseUrl !== undefined) next.baseUrl = cleanBaseUrl(patch.baseUrl);
  if (patch.model !== undefined) next.model = cleanModel(patch.model);
  for (const k of Object.keys(LIMITS)) {
    if (patch[k] !== undefined) next[k] = intIn(patch[k], { perMinute: 'Requests per minute', maxOutputTokens: 'Max output tokens', timeoutSeconds: 'Timeout' }[k], LIMITS[k]);
  }
  if (patch.maxTemperature !== undefined) {
    const t = Number(patch.maxTemperature);
    if (patch.maxTemperature === '' || patch.maxTemperature === null || !Number.isFinite(t) || t < TEMPERATURE_RANGE[0] || t > TEMPERATURE_RANGE[1]) {
      throw badRequest(`Max creativity must be a number from ${TEMPERATURE_RANGE[0]} to ${TEMPERATURE_RANGE[1]}.`, 'invalid_field');
    }
    next.maxTemperature = Math.round(t * 100) / 100;
  }
  for (const k of Object.keys(TEXT_LIMITS)) {
    if (patch[k] === undefined) continue;
    if (typeof patch[k] !== 'string') throw badRequest(`${TEXT_LABELS[k]} must be text.`, 'invalid_field');
    // Keep line breaks and tabs, drop other control characters.
    const text = [...patch[k]].filter((ch) => ch === '\n' || ch === '\t' || ch >= ' ').join('').trim();
    if (text.length > TEXT_LIMITS[k]) throw badRequest(`${TEXT_LABELS[k]} can be at most ${TEXT_LIMITS[k]} characters.`, 'invalid_field');
    if (text) next[k] = text;
    else delete next[k];
  }
  if (patch.apiKey !== undefined && patch.apiKey !== '') next.apiKeyEnc = encryptSecret(cleanKey(patch.apiKey));
  if (patch.clearKey === true) delete next.apiKeyEnc;

  for (const k of STORED_KEYS) {
    const now = next[k] ?? (k in TEXT_LIMITS ? '' : undefined);
    if (now !== undefined && now !== before[k]) changed.push(k);
  }
  if (patch.apiKey || patch.clearKey === true) changed.push('apiKey');

  await query(
    `INSERT INTO app_settings (key, value, updated_by) VALUES ('ai', $1, $2)
     ON CONFLICT (key) DO UPDATE SET value = $1, updated_at = now(), updated_by = $2`,
    [JSON.stringify(next), String(adminEmail ?? '').slice(0, 254)],
  );
  clearSettingsCache();
  return changed;
}

/** Drops every panel override; the .env values apply again. */
export async function resetAiSettings() {
  await query("DELETE FROM app_settings WHERE key = 'ai'");
  clearSettingsCache();
}

/**
 * Sends one tiny request to check a provider works. [candidate] may hold unsaved
 * baseUrl / model / apiKey from the form; anything missing falls back to what is saved.
 */
export async function testAiConnection(candidate = {}) {
  const current = await getAiConfig();
  const baseUrl = candidate.baseUrl ? cleanBaseUrl(candidate.baseUrl) : current.baseUrl;
  const model = candidate.model ? cleanModel(candidate.model) : current.model;
  const apiKey = candidate.apiKey ? cleanKey(candidate.apiKey) : current.apiKey;
  if (!apiKey) return { ok: false, message: 'No API key is set yet.', latencyMs: 0, model, provider: providerLabel(baseUrl) };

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
    message: ok ? 'Connected. The provider answered.' : explainFailure(r, apiKey),
  };
}
