import { Router } from 'express';
import { query } from '../db.js';
import { getAiSettingsView, resetAiSettings, saveAiSettings, testAiConnection } from '../settings.js';
import { audit } from './auth.js';

export const settingsRouter = Router();

const adminLabel = (req) => req.admin?.email ?? '';

// GET /api/admin/settings/ai — what is in use and where each value comes from. Never the key.
settingsRouter.get('/settings/ai', async (_req, res) => {
  res.json(await getAiSettingsView());
});

// GET /api/admin/settings/ai/health — the last 24 hours of provider calls, so a change can be judged.
settingsRouter.get('/settings/ai/health', async (_req, res) => {
  const { rows } = await query(
    `SELECT count(*) FILTER (WHERE kind = 'chat')::int AS ok,
            count(*) FILTER (WHERE kind = 'chat_error')::int AS errors,
            COALESCE(round(avg(latency_ms) FILTER (WHERE kind = 'chat')), 0)::int AS avg_latency_ms,
            COALESCE(round(percentile_cont(0.95) WITHIN GROUP (ORDER BY latency_ms) FILTER (WHERE kind = 'chat')), 0)::int AS p95_latency_ms,
            COALESCE(sum(COALESCE(prompt_tokens, 0) + COALESCE(completion_tokens, 0)), 0)::bigint AS tokens,
            max(created_at) FILTER (WHERE kind = 'chat') AS last_ok_at,
            max(created_at) FILTER (WHERE kind = 'chat_error') AS last_error_at,
            (SELECT error_code FROM ai_usage_events WHERE kind = 'chat_error' AND created_at > now() - interval '24 hours'
              ORDER BY created_at DESC LIMIT 1) AS last_error_code
       FROM ai_usage_events WHERE created_at > now() - interval '24 hours' AND kind IN ('chat', 'chat_error')`,
  );
  const r = rows[0];
  const total = r.ok + r.errors;
  res.json({
    calls: total,
    errors: r.errors,
    errorRate: total ? r.errors / total : 0,
    avgLatencyMs: r.avg_latency_ms,
    p95LatencyMs: r.p95_latency_ms,
    tokens: Number(r.tokens),
    lastOkAt: r.last_ok_at,
    lastErrorAt: r.last_error_at,
    lastErrorCode: r.last_error_code,
  });
});

// PUT /api/admin/settings/ai — partial update: { enabled?, baseUrl?, model?, apiKey?, clearKey?,
// perMinute?, maxOutputTokens?, timeoutSeconds?, maxTemperature?, instructions?, offMessage? }.
// Applies to the next request (this instance).
settingsRouter.put('/settings/ai', async (req, res) => {
  const changed = await saveAiSettings(req.body, adminLabel(req));
  // Field names only: the audit log must never hold a key.
  await audit(req, 'settings.ai.update', { type: 'settings', id: 'ai', label: 'AI provider', details: { changed } });
  res.json(await getAiSettingsView());
});

// DELETE /api/admin/settings/ai — forget every panel override and go back to the .env values.
settingsRouter.delete('/settings/ai', async (req, res) => {
  await resetAiSettings();
  await audit(req, 'settings.ai.reset', { type: 'settings', id: 'ai', label: 'AI provider' });
  res.json(await getAiSettingsView());
});

// POST /api/admin/settings/ai/test — { baseUrl?, model?, apiKey? } checks a provider with one tiny call.
// Unsaved form values are tested as given; anything left out uses what is saved.
settingsRouter.post('/settings/ai/test', async (req, res) => {
  const result = await testAiConnection(req.body ?? {});
  await audit(req, 'settings.ai.test', {
    type: 'settings',
    id: 'ai',
    label: 'AI provider',
    details: { ok: result.ok, model: result.model, provider: result.provider },
  });
  res.json(result);
});
