import { query } from '@/lib/db.js';
import { badRequest, cleanPassword, notFound, unauthorized } from '@/lib/http.js';
import { route } from '@/lib/route.js';
import { hashPassword, revokeAllRefreshTokens, verifyPassword } from '@/lib/security.js';
import { findById } from '@/lib/users.js';

export const dynamic = 'force-dynamic';

// POST /api/me/password
export const POST = route({}, async ({ userId, sessionId, body }) => {
  const user = await findById(userId);
  if (!user) throw notFound();
  if (!user.password_hash) {
    throw badRequest(
      'This account signs in with Google, so it has no password yet. Use “Forgot password” on the sign-in screen to add one.',
      'no_password',
    );
  }
  if (!(await verifyPassword(String(body.currentPassword ?? ''), user.password_hash))) {
    throw unauthorized('Your current password is incorrect.', 'invalid_credentials');
  }
  const next = cleanPassword(body.newPassword, 'New password');
  await query('UPDATE users SET password_hash = $2, updated_at = now() WHERE id = $1', [
    user.id,
    await hashPassword(next),
  ]);
  // Other devices are signed out; this one stays signed in.
  await revokeAllRefreshTokens(user.id, sessionId);
  return { ok: true };
});
