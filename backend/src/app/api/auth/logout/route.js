import { authLimit } from '@/lib/authFlow.js';
import { route } from '@/lib/route.js';
import { revokeRefreshToken } from '@/lib/security.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/logout
export const POST = route({ auth: false, limits: [authLimit] }, async ({ body }) => {
  await revokeRefreshToken(body?.refreshToken);
  return { ok: true };
});
