import { route } from '@/lib/route.js';
import { revokeAllRefreshTokens } from '@/lib/security.js';

export const dynamic = 'force-dynamic';

// POST /api/me/sessions/revoke-others — "sign out everywhere else".
export const POST = route({}, async ({ userId, sessionId }) => {
  await revokeAllRefreshTokens(userId, sessionId);
  return { ok: true };
});
