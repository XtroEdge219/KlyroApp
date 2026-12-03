import jwt from 'jsonwebtoken';
import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { config } from '../config.js';
import { query } from '../db.js';
import { cleanEmail, cleanPassword, HttpError, unauthorized } from '../http.js';
import { hashPassword, verifyPassword } from '../security.js';

// Admin tokens are a separate kind of JWT (`typ: 'admin'`): a user's access token is
// refused here and an admin token is refused by requireAuth, even though both are signed
// with the same secret.

const MAX_FAILED_LOGINS = 5;
const LOCK_MINUTES = 15;

const publicAdmin = (a) => ({ id: a.id, email: a.email, name: a.name });

function signAdminToken(admin) {
  return jwt.sign({ typ: 'admin', tv: admin.token_version }, config.jwtSecret, {
    subject: admin.id,
    expiresIn: config.admin.tokenTtlSeconds,
    algorithm: 'HS256',
  });
}

const expired = () => unauthorized('Your admin session has ended. Sign in again.', 'admin_session_expired');

/**
 * Express middleware. Verifies the admin token, then checks the database so that a
 * disabled admin, a password change or "sign out" takes effect on the very next request.
 * Sets req.admin = { id, email, name }.
 */
export async function requireAdmin(req, _res, next) {
  try {
    const [scheme, token] = (req.get('authorization') ?? '').split(' ');
    if (scheme?.toLowerCase() !== 'bearer' || !token) throw expired();
    let payload;
    try {
      payload = jwt.verify(token, config.jwtSecret, { algorithms: ['HS256'] });
    } catch {
      throw expired();
    }
    if (payload.typ !== 'admin' || !payload.sub) throw expired();
    const { rows } = await query('SELECT * FROM admins WHERE id = $1', [payload.sub]);
    const admin = rows[0];
    if (!admin || admin.disabled || admin.token_version !== payload.tv) throw expired();
    req.admin = publicAdmin(admin);
    next();
  } catch (e) {
    next(e);
  }
}

/**
 * Appends to the audit trail. Pass [db] (a transaction client) to make the entry part of
 * the same transaction as the change it records.
 * @param {{admin: {id: string, email: string}, ip?: string}} req
 * @param {string} action dotted name, e.g. `user.suspend`
 * @param {{type?: string, id?: string, label?: string, details?: object}} [target]
 */
export function audit(req, action, target = {}, db = { query }) {
  return db.query(
    `INSERT INTO admin_audit_log (admin_id, admin_email, action, target_type, target_id, target_label, details, ip)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8)`,
    [
      req.admin.id,
      req.admin.email,
      action,
      target.type ?? null,
      target.id ?? null,
      target.label ?? null,
      JSON.stringify(target.details ?? {}),
      String(req.ip ?? '').slice(0, 64),
    ],
  );
}

export const adminAuthRouter = Router();

const loginLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 20,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  message: { error: { message: 'Too many attempts. Try again in a few minutes.', code: 'rate_limited' } },
});

// POST /api/admin/auth/login
adminAuthRouter.post('/login', loginLimiter, async (req, res) => {
  const email = cleanEmail(req.body.email);
  const password = typeof req.body.password === 'string' ? req.body.password : '';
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
  await query('UPDATE admins SET failed_logins = 0, locked_until = NULL, last_login_at = now() WHERE id = $1', [
    admin.id,
  ]);
  req.admin = publicAdmin(admin);
  await audit(req, 'admin.login');
  res.json({ token: signAdminToken(admin), expiresIn: config.admin.tokenTtlSeconds, admin: publicAdmin(admin) });
});

// GET /api/admin/auth/me
adminAuthRouter.get('/me', requireAdmin, (req, res) => res.json({ admin: req.admin }));

// POST /api/admin/auth/logout — ends this admin's sessions on every browser.
adminAuthRouter.post('/logout', requireAdmin, async (req, res) => {
  await query('UPDATE admins SET token_version = token_version + 1 WHERE id = $1', [req.admin.id]);
  await audit(req, 'admin.logout');
  res.json({ ok: true });
});

// POST /api/admin/auth/password — { currentPassword, newPassword }; signs out other browsers.
adminAuthRouter.post('/password', requireAdmin, async (req, res) => {
  const { rows } = await query('SELECT * FROM admins WHERE id = $1', [req.admin.id]);
  const admin = rows[0];
  if (!(await verifyPassword(String(req.body.currentPassword ?? ''), admin.password_hash))) {
    throw unauthorized('Your current password is incorrect.', 'invalid_credentials');
  }
  const next = cleanPassword(req.body.newPassword, 'New password');
  const updated = await query(
    'UPDATE admins SET password_hash = $2, token_version = token_version + 1 WHERE id = $1 RETURNING *',
    [admin.id, await hashPassword(next)],
  );
  await audit(req, 'admin.password_change');
  res.json({ token: signAdminToken(updated.rows[0]), expiresIn: config.admin.tokenTtlSeconds });
});
