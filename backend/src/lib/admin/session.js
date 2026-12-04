import { config } from '../config.js';
import { query } from '../db.js';
import { cleanEmail, cleanPassword, HttpError, notFound, unauthorized } from '../http.js';
import { hashPassword, verifyPassword } from '../security.js';
import { audit, LOCK_MINUTES, MAX_FAILED_LOGINS, publicAdmin, signAdminToken } from './auth.js';

/** Per-IP cap on sign-in attempts (successful or not), for `route({ limits })`. */
export const LOGIN_LIMIT = {
  key: (ctx) => `admin-login:${ctx.ip}`,
  limit: 20,
  windowSeconds: 15 * 60,
  message: 'Too many attempts. Try again in a few minutes.',
};

// POST /api/admin/auth/login
export async function adminLogin(ctx) {
  // Same as every other admin route: with the panel switched off the API doesn't exist.
  if (!config.admin.enabled) throw notFound('Route not found.');
  const email = cleanEmail(ctx.body.email);
  const password = typeof ctx.body.password === 'string' ? ctx.body.password : '';
  const { rows } = await query('SELECT * FROM admins WHERE lower(email) = $1', [email]);
  const admin = rows[0];

  if (admin?.locked_until && admin.locked_until > new Date()) {
    const mins = Math.ceil((admin.locked_until - Date.now()) / 60_000);
    throw new HttpError(
      429,
      `Too many wrong passwords. Try again in ${mins} minute${mins === 1 ? '' : 's'}.`,
      'account_locked',
    );
  }
  // Always compare, even with no such admin, so timing doesn't reveal which emails exist.
  const ok = await verifyPassword(password, admin?.password_hash);
  if (!admin || admin.disabled || !ok) {
    if (admin) {
      await query(
        `UPDATE admins SET
           failed_logins = CASE WHEN failed_logins + 1 >= $2 THEN 0 ELSE failed_logins + 1 END,
           locked_until = CASE WHEN failed_logins + 1 >= $2
                               THEN now() + make_interval(mins => $3) ELSE locked_until END
         WHERE id = $1`,
        [admin.id, MAX_FAILED_LOGINS, LOCK_MINUTES],
      );
    }
    throw unauthorized('Incorrect email or password.', 'invalid_credentials');
  }
  await query('UPDATE admins SET failed_logins = 0, locked_until = NULL, last_login_at = now() WHERE id = $1', [admin.id]);
  await audit({ ...ctx, admin: publicAdmin(admin) }, 'admin.login');
  return { token: signAdminToken(admin), expiresIn: config.admin.tokenTtlSeconds, admin: publicAdmin(admin) };
}

// POST /api/admin/auth/logout — ends this admin's sessions on every browser.
export async function adminLogout(ctx) {
  await query('UPDATE admins SET token_version = token_version + 1 WHERE id = $1', [ctx.admin.id]);
  await audit(ctx, 'admin.logout');
  return { ok: true };
}

// POST /api/admin/auth/password — { currentPassword, newPassword }; signs out other browsers.
export async function adminChangePassword(ctx) {
  const { rows } = await query('SELECT * FROM admins WHERE id = $1', [ctx.admin.id]);
  const admin = rows[0];
  if (!(await verifyPassword(String(ctx.body.currentPassword ?? ''), admin.password_hash))) {
    throw unauthorized('Your current password is incorrect.', 'invalid_credentials');
  }
  const next = cleanPassword(ctx.body.newPassword, 'New password');
  const updated = await query(
    'UPDATE admins SET password_hash = $2, token_version = token_version + 1 WHERE id = $1 RETURNING *',
    [admin.id, await hashPassword(next)],
  );
  await audit(ctx, 'admin.password_change');
  return { token: signAdminToken(updated.rows[0]), expiresIn: config.admin.tokenTtlSeconds };
}
