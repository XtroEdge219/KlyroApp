import { assertCustomAiAllowed, testCustomAi } from '@/lib/aiAccess.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

// POST /api/me/custom-ai/test { baseUrl?, model?, apiKey? } → { ok, message, latencyMs }.
// Admin only. Limited so it can't be used to hammer arbitrary hosts.
export const POST = route(
  {
    limits: [{
      key: (ctx) => `custom-ai-test:${ctx.userId}`,
      limit: 10,
      windowSeconds: 60,
      message: 'Too many connection tests. Wait a minute and try again.',
    }],
  },
  async ({ userId, body }) => {
    await assertCustomAiAllowed(userId);
    return testCustomAi(userId, body);
  },
);
