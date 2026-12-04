import { authLimit, deliverCode, LOCK_MINUTES, MAX_FAILED_LOGINS, sessionFor } from '@/lib/authFlow.js';
import { query } from '@/lib/db.js';
import { cleanEmail, HttpError, unauthorized } from '@/lib/http.js';
import { json, route } from '@/lib/route.js';
import { verifyPassword } from '@/lib/security.js';
import { findByEmail } from '@/lib/users.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/login
export const POST = route({ auth: false, limits: [authLimit] }, async ({ body, userAgent }) => {
  const email = cleanEmail(body.email);
  const password = typeof body.password === 'string' ? body.password : '';
  const user = await findByEmail(email);
  if (user?.locked_until && user.locked_until > new Date()) {
    const mins = Math.ceil((user.locked_until - Date.now()) / 60_000);
    throw new HttpError(
      429,
      `Too many wrong passwords. Try again in ${mins} minute${mins === 1 ? '' : 's'}, or reset your password.`,
      'account_locked',
    );
  }
  const ok = await verifyPassword(password, user?.password_hash);
  if (!user || !ok) {
    if (user) {
      await query(
        `UPDATE users SET
           failed_logins = CASE WHEN failed_logins + 1 >= $2 THEN 0 ELSE failed_logins + 1 END,
           locked_until = CASE WHEN failed_logins + 1 >= $2
                               THEN now() + make_interval(mins => $3) ELSE locked_until END
         WHERE id = $1`,
        [user.id, MAX_FAILED_LOGINS, LOCK_MINUTES],
      );
    }
    throw unauthorized('Incorrect email or password.', 'invalid_credentials');
  }
  if (user.failed_logins || user.locked_until) {
    await query('UPDATE users SET failed_logins = 0, locked_until = NULL WHERE id = $1', [user.id]);
  }
  if (!user.email_verified) {
    const extra = await deliverCode(user, 'verify_email').catch(() => ({}));
    return json(
      {
        error: { message: 'Verify your email to continue. We sent you a new code.', code: 'email_not_verified' },
        email,
        ...extra,
      },
      403,
    );
  }
  return sessionFor(user, userAgent);
});
