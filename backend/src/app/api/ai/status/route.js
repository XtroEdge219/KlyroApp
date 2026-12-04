import { route } from '@/lib/route.js';
import { getAiConfig } from '@/lib/settings.js';

export const dynamic = 'force-dynamic';

// GET /api/ai/status — lets the app say whether built-in AI can be used.
export const GET = route({}, async () => {
  const cfg = await getAiConfig();
  // The admin's own "off" note is only shown while AI is switched off on purpose.
  const message = !cfg.enabled && cfg.offMessage ? { message: cfg.offMessage } : {};
  return { available: cfg.ready, ...message };
});
