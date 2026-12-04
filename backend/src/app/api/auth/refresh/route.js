import { authLimit } from '@/lib/authFlow.js';
import { config } from '@/lib/config.js';
import { unauthorized } from '@/lib/http.js';
import { route } from '@/lib/route.js';
import { rotateRefreshToken, signAccessToken } from '@/lib/security.js';
import { findById, publicUser } from '@/lib/users.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/refresh — rotates the refresh token.
export const POST = route({ auth: false, limits: [authLimit] }, async ({ body }) => {
  const rotated = await rotateRefreshToken(body.refreshToken);
  const user = rotated ? await findById(rotated.userId) : null;
  if (!user || user.suspended_at) throw unauthorized('Your session has expired. Sign in again.', 'session_expired');
  return {
    user: publicUser(user),
    accessToken: signAccessToken(user.id, rotated.sessionId),
    refreshToken: rotated.token,
    expiresIn: config.accessTtlSeconds,
  };
});
