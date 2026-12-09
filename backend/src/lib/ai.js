import { runAfterResponse } from './background.js';
import { query } from './db.js';
import { badRequest, HttpError } from './http.js';
import { isTopPlan } from './plans.js';
import { enforceLimit, resetLimits } from './ratelimit.js';
import { getLimits } from './subscriptions.js';

// Helpers for the app's built-in AI route (/api/ai/chat). The provider key lives only on the server;
// the app talks to the route with its normal sign-in token and never sees the key or picks the model.
// Which provider/model/limits apply is decided by the admin panel (settings.js).

const MAX_MESSAGES = 40;
const MAX_TEXT_CHARS = 120_000;
const MAX_IMAGES = 6;
// base64 of a 10 MB photo is ~13.4 MB.
const MAX_IMAGE_CHARS = 14_000_000;

/**
 * Per-user burst guard: at most `perMinute` calls per minute (fixed window), counted in Postgres so
 * it holds across serverless instances.
 */
export const enforceAiBurst = (userId, perMinute) =>
  enforceLimit({
    key: `ai:${userId}`,
    limit: perMinute,
    windowSeconds: 60,
    message: 'You’re going a little fast. Wait a moment and try again.',
  });

/** Clears the burst counters (tests). */
export const resetAiRateLimit = () => resetLimits('ai:');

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
 * holds across restarts and several instances (the per-minute window is only a burst guard).
 */
export async function assertDailyAllowance(userId) {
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
export function logEvent(userId, kind, fields = {}) {
  runAfterResponse(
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
    ).catch((e) => console.error('[ai] usage log failed:', e.message)),
  );
}

/** Smallest answer budget a request may ask for. */
export const MIN_OUTPUT_TOKENS = 64;

/**
 * The answer length for one call: what the app asked for (`maxTokens`, sized to the task: a hint, a
 * scan, a 10-question quiz…) but never above the admin's cap. Without a usable request the cap applies.
 * Output tokens are most of the bill, so a small budget per task is the main saving.
 */
export function outputBudget(requested, cap) {
  const n = Number(requested);
  if (!Number.isFinite(n) || n <= 0) return cap;
  return Math.min(cap, Math.max(MIN_OUTPUT_TOKENS, Math.round(n)));
}

/**
 * Adds the admin's tutor instructions after the app's own leading system messages. Plain-text chat only:
 * JSON (quiz) and image (scan) requests keep their exact prompts.
 */
export function withInstructions(messages, instructions, wantsJson) {
  if (!instructions || wantsJson || messages.some((m) => typeof m.content !== 'string')) return messages;
  const at = messages.findIndex((m) => m.role !== 'system');
  const note = { role: 'system', content: `Extra instructions from the school:\n${instructions}` };
  const i = at === -1 ? messages.length : at;
  return [...messages.slice(0, i), note, ...messages.slice(i)];
}
