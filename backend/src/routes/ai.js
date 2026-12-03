import { Router } from 'express';
import { callProvider, readUsage } from '../aiProvider.js';
import { query } from '../db.js';
import { badRequest, HttpError } from '../http.js';
import { getAiConfig } from '../settings.js';
import { isTopPlan } from '../plans.js';
import { getLimits } from '../subscriptions.js';

// The app's built-in AI. The provider key lives only here; the app talks to this
// route with its normal sign-in token and never sees the key or picks the model.
// Which provider/model/limits apply is decided by the admin panel (src/settings.js).
export const aiRouter = Router();

const MAX_MESSAGES = 40;
const MAX_TEXT_CHARS = 120_000;
const MAX_IMAGES = 6;
// base64 of a 10 MB photo is ~13.4 MB.
const MAX_IMAGE_CHARS = 14_000_000;

// Per-user sliding window. In memory: fine for a single instance, move to Redis
// (or the database) before running several.
const WINDOW_MS = 60_000;
const hits = new Map();
export function resetAiRateLimit() {
  hits.clear();
}

function allow(userId, perMinute, now = Date.now()) {
  const recent = (hits.get(userId) ?? []).filter((t) => now - t < WINDOW_MS);
  if (recent.length >= perMinute) {
    hits.set(userId, recent);
    return false;
  }
  recent.push(now);
  hits.set(userId, recent);
  return true;
}

/** Only plain text and inline images get through; nothing else is forwarded. */
export function cleanMessages(value) {
  if (!Array.isArray(value) || value.length === 0 || value.length > MAX_MESSAGES) {
    throw badRequest('Send between 1 and 40 messages.', 'invalid_messages');
  }
  let chars = 0;
  let images = 0;
  const out = value.map((m) => {
    const role = m?.role;
    if (role !== 'system' && role !== 'user' && role !== 'assistant') {
      throw badRequest('Unknown message role.', 'invalid_messages');
    }
    if (typeof m.content === 'string') {
      chars += m.content.length;
      return { role, content: m.content };
    }
    if (!Array.isArray(m.content) || role !== 'user') {
      throw badRequest('Message content must be text.', 'invalid_messages');
    }
    const parts = m.content.map((p) => {
      if (p?.type === 'text' && typeof p.text === 'string') {
        chars += p.text.length;
        return { type: 'text', text: p.text };
      }
      const url = p?.image_url?.url;
      if (
        p?.type === 'image_url' &&
        typeof url === 'string' &&
        /^data:image\/(png|jpe?g|webp);base64,[A-Za-z0-9+/=]+$/.test(url) &&
        url.length <= MAX_IMAGE_CHARS
      ) {
        images += 1;
        return { type: 'image_url', image_url: { url } };
      }
      throw badRequest('Only text and PNG, JPEG or WebP images can be sent.', 'invalid_messages');
    });
    return { role, content: parts };
  });
  if (chars > MAX_TEXT_CHARS) throw badRequest('That message is too long.', 'too_large');
  if (images > MAX_IMAGES) throw badRequest('Too many images in one request.', 'too_large');
  return out;
}

/**
 * The plan's AI allowance: answered calls over the last 24 hours. Kept in Postgres so it
 * holds across restarts and several instances (the per-minute window above is only a burst guard).
 */
async function assertDailyAllowance(userId) {
  const { plan, limits } = await getLimits(userId);
  const { rows } = await query(
    `SELECT count(*)::int AS n FROM ai_usage_events
      WHERE user_id = $1 AND kind = 'chat' AND created_at > now() - interval '24 hours'`,
    [userId],
  );
  if (rows[0].n >= limits.aiRequestsPerDay) {
    throw new HttpError(
      429,
      isTopPlan(plan)
        ? 'You’ve reached today’s AI limit. It frees up again within 24 hours.'
        : `You’ve used today’s ${limits.aiRequestsPerDay} AI requests on your plan. Try again tomorrow or upgrade for more.`,
      'daily_limit',
    );
  }
}

/** Writes one telemetry row for the admin panel; bookkeeping must never fail a request. */
function logEvent(userId, kind, fields = {}) {
  query(
    `INSERT INTO ai_usage_events (user_id, kind, model, provider, prompt_tokens, completion_tokens, latency_ms, error_code)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
    [
      userId,
      kind,
      fields.model ?? null,
      fields.provider ?? null,
      fields.promptTokens ?? null,
      fields.completionTokens ?? null,
      fields.latencyMs ?? null,
      fields.errorCode ?? null,
    ],
  ).catch((e) => console.error('[ai] usage log failed:', e.message));
}

// GET /api/ai/status — lets the app say whether built-in AI can be used.
aiRouter.get('/status', async (_req, res) => {
  const cfg = await getAiConfig();
  // The admin's own "off" note is only shown while AI is switched off on purpose.
  const message = !cfg.enabled && cfg.offMessage ? { message: cfg.offMessage } : {};
  res.json({ available: cfg.ready, ...message });
});

/** Adds the admin's tutor instructions after the app's own leading system messages. Plain-text chat only:
 *  JSON (quiz) and image (scan) requests keep their exact prompts. */
function withInstructions(messages, instructions, wantsJson) {
  if (!instructions || wantsJson || messages.some((m) => typeof m.content !== 'string')) return messages;
  const at = messages.findIndex((m) => m.role !== 'system');
  const note = { role: 'system', content: `Extra instructions from the school:\n${instructions}` };
  const i = at === -1 ? messages.length : at;
  return [...messages.slice(0, i), note, ...messages.slice(i)];
}

// POST /api/ai/chat — { messages, temperature?, json? } → the provider's completion.
aiRouter.post('/chat', async (req, res) => {
  const cfg = await getAiConfig();
  if (!cfg.ready) {
    throw new HttpError(503, (!cfg.enabled && cfg.offMessage) || 'Built-in AI isn’t available right now.', 'ai_unavailable');
  }
  if (req.user.aiBlocked) {
    throw new HttpError(403, 'AI features are turned off for your account. Contact support.', 'ai_blocked');
  }
  const messages = cleanMessages(req.body?.messages);
  // The admin can cap creativity; the app's own request is never raised above the cap.
  const temperature = Math.min(cfg.maxTemperature, 1, Math.max(0, Number(req.body?.temperature ?? 0.4) || 0));
  const wantsJson = req.body?.json === true;
  if (!allow(req.userId, cfg.perMinute)) {
    throw new HttpError(429, 'You’re going a little fast. Wait a moment and try again.', 'rate_limited');
  }

  await assertDailyAllowance(req.userId);

  const provider = { baseUrl: cfg.baseUrl, apiKey: cfg.apiKey, timeoutMs: cfg.timeoutSeconds * 1000 };
  const body = {
    model: cfg.model,
    messages: withInstructions(messages, cfg.instructions, wantsJson),
    temperature,
    max_tokens: cfg.maxOutputTokens,
    ...(wantsJson ? { response_format: { type: 'json_object' } } : {}),
  };
  const meta = { model: cfg.model, provider: cfg.provider };
  let out = await callProvider(provider, body);
  if (out.status === 400 && wantsJson && /response_format/i.test(out.text)) {
    delete body.response_format;
    out = await callProvider(provider, body);
  }
  if (out.status === 0) {
    logEvent(req.userId, 'chat_error', { ...meta, latencyMs: out.latencyMs, errorCode: out.failure });
    throw new HttpError(504, 'The AI service took too long to respond. Try again.', 'ai_timeout');
  }
  if (out.status < 200 || out.status >= 300) {
    logEvent(req.userId, 'chat_error', { ...meta, latencyMs: out.latencyMs, errorCode: `http_${out.status}` });
    if (out.status === 429) {
      throw new HttpError(429, 'The AI service is busy. Try again in a moment.', 'ai_busy');
    }
    // The provider's message can name the key or the account; log it, don't forward it.
    console.error(`AI provider answered ${out.status}: ${out.text.slice(0, 300)}`);
    throw new HttpError(502, 'The AI service had a problem. Try again shortly.', 'ai_failed');
  }
  logEvent(req.userId, 'chat', { ...meta, ...readUsage(out.text), latencyMs: out.latencyMs });
  res.type('application/json').send(out.text);
});
