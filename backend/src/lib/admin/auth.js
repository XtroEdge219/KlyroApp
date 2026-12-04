import jwt from 'jsonwebtoken';
import { config } from '../config.js';
import { query } from '../db.js';
import { unauthorized } from '../http.js';
import { bearerToken } from '../security.js';

// Admin tokens are a separate kind of JWT (`typ: 'admin'`): a user's access token is
// refused here and an admin token is refused by authenticate(), even though both are signed
// with the same secret.

export const MAX_FAILED_LOGINS = 5;
export const LOCK_MINUTES = 15;

export const publicAdmin = (a) => ({ id: a.id, email: a.email, name: a.name });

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
 * change or "sign out" takes effect on the very next request. Returns { id, email, name }.
 */
export async function authenticateAdmin(req) {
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
