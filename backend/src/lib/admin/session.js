import jwt from 'jsonwebtoken';
import { config } from '../config.js';
import { query } from '../db.js';
import { cleanEmail, cleanPassword, HttpError, notFound, unauthorized } from '../http.js';
import { hashPassword, verifyPassword } from '../security.js';
import { decryptSecret, encryptSecret } from '../settings.js';
import { audit, LOCK_MINUTES, MAX_FAILED_LOGINS, publicAdmin, signAdminToken } from './auth.js';
import { assertIpAllowed, getSecuritySettings } from './security.js';
import { hashRecovery, looksLikeRecovery, newRecoveryCodes, newSecret, otpauthUrl, verifyCode } from './twoFactor.js';

/** Per-IP cap on sign-in attempts (successful or not), for `route({ limits })`. Shared by both sign-in steps. */
export const LOGIN_LIMIT = {
  key: (ctx) => `admin-login:${ctx.ip}`,
  limit: 20,
  windowSeconds: 15 * 60,
  message: 'Too many attempts. Try again in a few minutes.',
};

// Between the password and the authenticator code the browser holds a short-lived ticket, not a session.
const TICKET_SECONDS = 5 * 60;
const signTicket = (admin) =>
  jwt.sign({ typ: 'admin-2fa', tv: admin.token_version }, config.jwtSecret, { subject: admin.id, expiresIn: TICKET_SECONDS, algorithm: 'HS256' });

async function lockCheck(admin) {
  if (admin?.locked_until && admin.locked_until > new Date()) {
    const mins = Math.ceil((admin.locked_until - Date.now()) / 60_000);
    throw new HttpError(429, `Too many wrong attempts. Try again in ${mins} minute${mins === 1 ? '' : 's'}.`, 'account_locked');
  }
}

/** A wrong password or code: counts towards the 15-minute lock. */
const countFailure = (admin) =>
  query(
    `UPDATE admins SET
       failed_logins = CASE WHEN failed_logins + 1 >= $2 THEN 0 ELSE failed_logins + 1 END,
       locked_until = CASE WHEN failed_logins + 1 >= $2
                           THEN now() + make_interval(mins => $3) ELSE locked_until END
     WHERE id = $1`,
    [admin.id, MAX_FAILED_LOGINS, LOCK_MINUTES],
  );

/** Issues the session and records the sign-in. */
async function finishLogin(ctx, admin, details = {}) {
  await query('UPDATE admins SET failed_logins = 0, locked_until = NULL, last_login_at = now(), last_login_ip = $2 WHERE id = $1', [
    admin.id,
    String(ctx.ip ?? '').slice(0, 64),
  ]);
  await audit({ ...ctx, admin: publicAdmin(admin) }, 'admin.login', { details });
  const security = await getSecuritySettings();
  return {
    token: signAdminToken(admin),
    expiresIn: config.admin.tokenTtlSeconds,
    admin: publicAdmin(admin),
    // The panel shows the matching setup screen first; the API refuses everything else until it's done.
    setupTwoFactor: !admin.totp_enabled_at && security.requireTwoFactor,
  };
}

// POST /api/admin/auth/login — { email, password } → a session, or { twoFactor: true, ticket } when the
// account uses two-step sign-in (then POST /api/admin/auth/login/verify).
export async function adminLogin(ctx) {
  // Same as every other admin route: with the panel switched off the API doesn't exist.
  if (!config.admin.enabled) throw notFound('Route not found.');
  await assertIpAllowed(ctx.ip);
  const email = cleanEmail(ctx.body.email);
  const password = typeof ctx.body.password === 'string' ? ctx.body.password : '';
  const { rows } = await query('SELECT * FROM admins WHERE lower(email) = $1', [email]);
  const admin = rows[0];

  await lockCheck(admin);
  // Always compare, even with no such admin, so timing doesn't reveal which emails exist.
  const ok = await verifyPassword(password, admin?.password_hash);
  if (!admin || admin.disabled || !ok) {
    if (admin) await countFailure(admin);
    throw unauthorized('Incorrect email or password.', 'invalid_credentials');
  }
  if (admin.totp_enabled_at) return { twoFactor: true, ticket: signTicket(admin), expiresIn: TICKET_SECONDS };
  return finishLogin(ctx, admin);
}

// POST /api/admin/auth/login/verify — { ticket, code } where code is the authenticator's 6 digits or a recovery code.
export async function adminLoginVerify(ctx) {
  if (!config.admin.enabled) throw notFound('Route not found.');
  await assertIpAllowed(ctx.ip);
  const restart = () => unauthorized('This sign-in took too long. Enter your password again.', 'ticket_expired');
  let payload;
  try {
    payload = jwt.verify(String(ctx.body.ticket ?? ''), config.jwtSecret, { algorithms: ['HS256'] });
  } catch {
    throw restart();
  }
  if (payload.typ !== 'admin-2fa' || !payload.sub) throw restart();
  const { rows } = await query('SELECT * FROM admins WHERE id = $1', [payload.sub]);
  const admin = rows[0];
  if (!admin || admin.disabled || admin.token_version !== payload.tv || !admin.totp_enabled_at) throw restart();
  await lockCheck(admin);

  const code = String(ctx.body.code ?? '');
  if (looksLikeRecovery(code)) {
    const hash = hashRecovery(code);
    // Removing the code in the same statement that checks it makes each code single-use even under races.
    const used = await query(
      `UPDATE admins SET recovery_codes = recovery_codes - $2 WHERE id = $1 AND recovery_codes ? $2
       RETURNING jsonb_array_length(recovery_codes) AS left`,
      [admin.id, hash],
    );
    if (!used.rowCount) {
      await countFailure(admin);
      throw unauthorized('That recovery code is wrong or was already used.', 'invalid_code');
    }
    const out = await finishLogin(ctx, admin, { twoFactor: 'recovery', recoveryCodesLeft: used.rows[0].left });
    return { ...out, recoveryCodesLeft: used.rows[0].left };
  }

  const secret = decryptSecret(admin.totp_secret_enc);
  const step = secret ? verifyCode(secret, code, { lastStep: Number(admin.totp_last_step) }) : null;
  if (step === null) {
    await countFailure(admin);
    throw unauthorized('That code is not right. Check the time on your phone and use the newest code.', 'invalid_code');
  }
  // Conditional on the old value, so two requests carrying the same code cannot both succeed.
  const claimed = await query('UPDATE admins SET totp_last_step = $2 WHERE id = $1 AND totp_last_step < $2', [admin.id, step]);
  if (!claimed.rowCount) throw unauthorized('That code was already used. Wait for the next one.', 'invalid_code');
  return finishLogin(ctx, admin, { twoFactor: 'app' });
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
  if (next === String(ctx.body.currentPassword)) throw new HttpError(400, 'Choose a password different from the current one.', 'invalid_field');
  const updated = await query(
    'UPDATE admins SET password_hash = $2, must_change_password = false, token_version = token_version + 1 WHERE id = $1 RETURNING *',
    [admin.id, await hashPassword(next)],
  );
  await audit(ctx, 'admin.password_change');
  return { token: signAdminToken(updated.rows[0]), expiresIn: config.admin.tokenTtlSeconds, admin: publicAdmin(updated.rows[0]) };
}

// ───────── Two-step sign-in for the signed-in admin ─────────

async function me(ctx) {
  const { rows } = await query('SELECT * FROM admins WHERE id = $1', [ctx.admin.id]);
  return rows[0];
}

// GET /api/admin/auth/2fa — status for the security page.
export async function twoFactorStatus(ctx) {
  const admin = await me(ctx);
  return {
    enabled: Boolean(admin.totp_enabled_at),
    enabledAt: admin.totp_enabled_at?.toISOString() ?? null,
    recoveryCodesLeft: Array.isArray(admin.recovery_codes) ? admin.recovery_codes.length : 0,
    required: (await getSecuritySettings()).requireTwoFactor,
  };
}

// POST /api/admin/auth/2fa/setup — starts (or restarts) setup: a new secret the app scans. Nothing changes for
// sign-in until /enable confirms a code from it.
export async function twoFactorSetup(ctx) {
  const admin = await me(ctx);
  if (admin.totp_enabled_at) throw new HttpError(409, 'Two-step sign-in is already on. Turn it off first to move it to a new phone.', 'already_enabled');
  const secret = newSecret();
  await query('UPDATE admins SET totp_secret_enc = $2, totp_last_step = 0 WHERE id = $1', [admin.id, encryptSecret(secret)]);
  return { secret, otpauthUrl: otpauthUrl(secret, admin.email) };
}

// POST /api/admin/auth/2fa/enable — { code } from the app that scanned the setup secret → recovery codes (shown once).
export async function twoFactorEnable(ctx) {
  const admin = await me(ctx);
  if (admin.totp_enabled_at) throw new HttpError(409, 'Two-step sign-in is already on.', 'already_enabled');
  const secret = decryptSecret(admin.totp_secret_enc);
  if (!secret) throw new HttpError(409, 'Start the setup again: scan the new QR code, then enter its code.', 'setup_missing');
  const step = verifyCode(secret, ctx.body.code);
  if (step === null) throw new HttpError(400, 'That code is not right. Enter the 6 digits your app shows now.', 'invalid_code');
  const { codes, hashes } = newRecoveryCodes();
  await query('UPDATE admins SET totp_enabled_at = now(), totp_last_step = $2, recovery_codes = $3 WHERE id = $1', [
    admin.id,
    step,
    JSON.stringify(hashes),
  ]);
  await audit(ctx, 'admin.2fa.enable', { type: 'admin', id: admin.id, label: admin.email });
  return { enabled: true, recoveryCodes: codes };
}

/** Password plus a current code (or a recovery code): what turning protection down requires. */
async function confirmIdentity(ctx, admin) {
  if (!(await verifyPassword(String(ctx.body.password ?? ''), admin.password_hash))) {
    throw unauthorized('Your password is incorrect.', 'invalid_credentials');
  }
  const code = String(ctx.body.code ?? '');
  if (looksLikeRecovery(code)) {
    if (!(admin.recovery_codes ?? []).includes(hashRecovery(code))) throw new HttpError(400, 'That recovery code is wrong or was already used.', 'invalid_code');
    return;
  }
  const secret = decryptSecret(admin.totp_secret_enc);
  if (!secret || verifyCode(secret, code, { lastStep: Number(admin.totp_last_step) }) === null) {
    throw new HttpError(400, 'That code is not right. Enter the 6 digits your app shows now.', 'invalid_code');
  }
}

// POST /api/admin/auth/2fa/disable — { password, code }
export async function twoFactorDisable(ctx) {
  const admin = await me(ctx);
  if (!admin.totp_enabled_at) return { enabled: false };
  if ((await getSecuritySettings()).requireTwoFactor) {
    throw new HttpError(409, 'Two-step sign-in is required for every admin, so it can’t be turned off. Set it up again on a new phone instead.', 'two_factor_required');
  }
  await confirmIdentity(ctx, admin);
  await query("UPDATE admins SET totp_secret_enc = NULL, totp_enabled_at = NULL, totp_last_step = 0, recovery_codes = '[]' WHERE id = $1", [admin.id]);
  await audit(ctx, 'admin.2fa.disable', { type: 'admin', id: admin.id, label: admin.email });
  return { enabled: false };
}

// POST /api/admin/auth/2fa/recovery-codes — { password, code } → a fresh set; the old codes stop working.
export async function twoFactorNewRecoveryCodes(ctx) {
  const admin = await me(ctx);
  if (!admin.totp_enabled_at) throw new HttpError(409, 'Turn on two-step sign-in first.', 'not_enabled');
  await confirmIdentity(ctx, admin);
  const { codes, hashes } = newRecoveryCodes();
  await query('UPDATE admins SET recovery_codes = $2 WHERE id = $1', [admin.id, JSON.stringify(hashes)]);
  await audit(ctx, 'admin.2fa.recovery_codes', { type: 'admin', id: admin.id, label: admin.email });
  return { recoveryCodes: codes };
}
