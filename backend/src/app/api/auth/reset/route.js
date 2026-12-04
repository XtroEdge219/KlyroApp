import { authLimit } from '@/lib/authFlow.js';
import { query } from '@/lib/db.js';
import { cleanPassword } from '@/lib/http.js';
import { route } from '@/lib/route.js';
import { hashPassword, redeemResetToken, revokeAllRefreshTokens } from '@/lib/security.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/reset — sets a new password and signs out every device.
export const POST = route({ auth: false, limits: [authLimit] }, async ({ body }) => {
  const password = cleanPassword(body.password, 'New password');
  const userId = await redeemResetToken(body.resetToken);
  await query(
    `UPDATE users SET password_hash = $2, email_verified = true, failed_logins = 0,
            locked_until = NULL, updated_at = now() WHERE id = $1`,
    [userId, await hashPassword(password)],
  );
  await revokeAllRefreshTokens(userId);
  return { ok: true };
});
