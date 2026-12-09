import jwt from 'jsonwebtoken';
import { config } from '../config.js';
import { query } from '../db.js';
import { HttpError, unauthorized } from '../http.js';
import { bearerToken } from '../security.js';
import { assertIpAllowed, getSecuritySettings } from './security.js';

// Admin tokens are a separate kind of JWT (`typ: 'admin'`): a user's access token is
// refused here and an admin token is refused by authenticate(), even though both are signed
// with the same secret.

export const MAX_FAILED_LOGINS = 5;
export const LOCK_MINUTES = 15;

export const publicAdmin = (a) => ({
  id: a.id,
  email: a.email,
  name: a.name,
  twoFactor: Boolean(a.totp_enabled_at),
  mustChangePassword: Boolean(a.must_change_password),
});

// Paths an admin can still reach while the panel insists on a new password or on two-step sign-in being set up.
const SETUP_PATHS = /^\/api\/admin\/auth\//;

export function signAdminToken(admin) {
  return jwt.sign({ typ: 'admin', tv: admin.token_version }, config.jwtSecret, {
    subject: admin.id,
    expiresIn: config.admin.tokenTtlSeconds,
    algorithm: 'HS256',
  });
}

const expired = () => unauthorized('Your admin session has ended. Sign in again.', 'admin_session_expired');

/**
 * Verifies the admin token, then checks the database so that a disabled admin, a password
 * change or "sign out" takes effect on the very next request. Also applies the panel's sign-in rules
 * (IP allowlist, required two-step sign-in, a temporary password that must be replaced).
 * Returns publicAdmin(row).
 */
export async function authenticateAdmin(req, ip) {
  await assertIpAllowed(ip);
  const token = bearerToken(req);
  if (!token) throw expired();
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
  const path = new URL(req.url).pathname;
  if (!SETUP_PATHS.test(path)) {
    if (admin.must_change_password) {
      throw new HttpError(403, 'Choose a new password before using the panel.', 'password_change_required');
    }
    if (!admin.totp_enabled_at && (await getSecuritySettings()).requireTwoFactor) {
      throw new HttpError(403, 'Set up two-step sign-in before using the panel.', 'two_factor_required');
    }
  }
  return publicAdmin(admin);
}

/**
 * Appends to the audit trail. Pass [db] (a transaction client) to make the entry part of
 * the same transaction as the change it records.
 * @param {{admin: {id: string, email: string}, ip?: string}} ctx the route context
 * @param {string} action dotted name, e.g. `user.suspend`
 * @param {{type?: string, id?: string, label?: string, details?: object}} [target]
 */
export function audit(ctx, action, target = {}, db = { query }) {
  return db.query(
    `INSERT INTO admin_audit_log (admin_id, admin_email, action, target_type, target_id, target_label, details, ip)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8)`,
    [
      ctx.admin.id,
      ctx.admin.email,
      action,
      target.type ?? null,
      target.id ?? null,
      target.label ?? null,
      JSON.stringify(target.details ?? {}),
      String(ctx.ip ?? '').slice(0, 64),
    ],
  );
}
