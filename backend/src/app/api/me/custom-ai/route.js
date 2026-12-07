import { assertCustomAiAllowed, clearCustomAi, getCustomAiView, saveCustomAi } from '@/lib/aiAccess.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

// /api/me/custom-ai — the account's own AI model. Admin only (403 `forbidden` for everyone else);
// the key is write-only.

// GET → { enabled, baseUrl, model, preset, provider, keySet, keyHint, updatedAt }
export const GET = route({}, async ({ userId }) => {
  await assertCustomAiAllowed(userId);
  return getCustomAiView(userId);
});

// PUT { enabled?, baseUrl, model, apiKey? } → the saved view. `{ enabled: false }` alone turns it off.
export const PUT = route({}, async ({ userId, body }) => {
  await assertCustomAiAllowed(userId);
  return saveCustomAi(userId, body);
});

// DELETE → forgets the custom model and its key.
export const DELETE = route({}, async ({ userId }) => {
  await assertCustomAiAllowed(userId);
  await clearCustomAi(userId);
  return { ok: true };
});
