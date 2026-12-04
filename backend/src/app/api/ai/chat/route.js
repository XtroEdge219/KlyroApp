import {
  assertDailyAllowance,
  cleanMessages,
  enforceAiBurst,
  logEvent,
  withInstructions,
} from '@/lib/ai.js';
import { callProvider, readUsage } from '@/lib/aiProvider.js';
import { HttpError } from '@/lib/http.js';
import { route } from '@/lib/route.js';
import { getAiConfig } from '@/lib/settings.js';

export const dynamic = 'force-dynamic';
// Vision (scan) requests carry photos and the provider can be slow; Vercel caps this per plan.
export const maxDuration = 120;

// POST /api/ai/chat — { messages, temperature?, json? } → the provider's completion.
// Photos for the scan are the biggest bodies the API accepts (20 MB here; Vercel itself caps
// request bodies at 4.5 MB, see README).
export const POST = route({ maxBody: 20 * 1024 * 1024 }, async ({ userId, user, body }) => {
  const cfg = await getAiConfig();
  if (!cfg.ready) {
    throw new HttpError(503, (!cfg.enabled && cfg.offMessage) || 'Built-in AI isn’t available right now.', 'ai_unavailable');
  }
  if (user.aiBlocked) {
    throw new HttpError(403, 'AI features are turned off for your account. Contact support.', 'ai_blocked');
  }
  const messages = cleanMessages(body.messages);
  // The admin can cap creativity; the app's own request is never raised above the cap.
  const temperature = Math.min(cfg.maxTemperature, 1, Math.max(0, Number(body.temperature ?? 0.4) || 0));
  const wantsJson = body.json === true;
  await enforceAiBurst(userId, cfg.perMinute);
  await assertDailyAllowance(userId);

  const provider = { baseUrl: cfg.baseUrl, apiKey: cfg.apiKey, timeoutMs: cfg.timeoutSeconds * 1000 };
  const payload = {
    model: cfg.model,
    messages: withInstructions(messages, cfg.instructions, wantsJson),
    temperature,
    max_tokens: cfg.maxOutputTokens,
    ...(wantsJson ? { response_format: { type: 'json_object' } } : {}),
  };
  const meta = { model: cfg.model, provider: cfg.provider };
  let out = await callProvider(provider, payload);
  if (out.status === 400 && wantsJson && /response_format/i.test(out.text)) {
    delete payload.response_format;
    out = await callProvider(provider, payload);
  }
  if (out.status === 0) {
    logEvent(userId, 'chat_error', { ...meta, latencyMs: out.latencyMs, errorCode: out.failure });
    throw new HttpError(504, 'The AI service took too long to respond. Try again.', 'ai_timeout');
  }
  if (out.status < 200 || out.status >= 300) {
    logEvent(userId, 'chat_error', { ...meta, latencyMs: out.latencyMs, errorCode: `http_${out.status}` });
    if (out.status === 429) {
      throw new HttpError(429, 'The AI service is busy. Try again in a moment.', 'ai_busy');
    }
    // The provider's message can name the key or the account; log it, don't forward it.
    console.error(`AI provider answered ${out.status}: ${out.text.slice(0, 300)}`);
    throw new HttpError(502, 'The AI service had a problem. Try again shortly.', 'ai_failed');
  }
  logEvent(userId, 'chat', { ...meta, ...readUsage(out.text), latencyMs: out.latencyMs });
  return new Response(out.text, { headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } });
});
