import crypto from 'node:crypto';
import bcrypt from 'bcryptjs';
import jwt from 'jsonwebtoken';
import { touchActivity } from './activity.js';
import { config } from './config.js';
import { query } from './db.js';
import { HttpError, suspended, unauthorized } from './http.js';

const BCRYPT_COST = 11;
// Compared against when the account does not exist so timing doesn't reveal it (hashed on first use).
let dummyHash;
const getDummyHash = () => (dummyHash ??= bcrypt.hash('not-a-real-password', BCRYPT_COST));

const sha256 = (value) => crypto.createHash('sha256').update(value).digest('hex');

export const hashPassword = (plain) => bcrypt.hash(plain, BCRYPT_COST);

export async function verifyPassword(plain, hash) {
  const ok = await bcrypt.compare(plain, hash ?? (await getDummyHash()));
  return ok && Boolean(hash);
}

// ───────── Access tokens ─────────

export function signAccessToken(userId, sessionId) {
  return jwt.sign({ typ: 'access', sid: sessionId }, config.jwtSecret, {
    subject: userId,
    expiresIn: config.accessTtlSeconds,
    algorithm: 'HS256',
  });
}

export function verifyAccessToken(token) {
  try {
    const p = jwt.verify(token, config.jwtSecret, { algorithms: ['HS256'] });
    if (p.typ !== 'access' || !p.sub || !p.sid) throw new Error('wrong token type');
    return { userId: p.sub, sessionId: p.sid };
  } catch {
    throw unauthorized('Your session has expired.', 'token_expired');
  }
}

/** The token of an `Authorization: Bearer <token>` header, or null. */
export function bearerToken(req) {
  const [scheme, token] = (req.headers.get('authorization') ?? '').split(' ');
  return scheme?.toLowerCase() === 'bearer' && token ? token : null;
}

/**
 * Verifies the Bearer token, then checks against the database that the session was not revoked
 * and the account still exists, so "sign out of that device" and role changes take effect
 * immediately. Returns { userId, sessionId, user: { id, role, aiBlocked } }.
 */
export async function authenticate(req) {
  const token = bearerToken(req);
  if (!token) throw unauthorized('Sign in to continue.');
  const { userId, sessionId } = verifyAccessToken(token);
  const { rows } = await query(
    `SELECT u.id, u.role, u.suspended_at, u.ai_blocked FROM users u
       JOIN refresh_tokens s ON s.user_id = u.id
      WHERE u.id = $1 AND s.session_id = $2 AND s.expires_at > now()`,
    [userId, sessionId],
  );
  if (!rows[0]) throw unauthorized('This session was signed out. Sign in again.', 'session_revoked');
  // Suspending revokes every session, so this is the backstop for a race, not the main path.
  if (rows[0].suspended_at) throw suspended();
  touchActivity(userId);
  return { userId, sessionId, user: { id: userId, role: rows[0].role, aiBlocked: rows[0].ai_blocked } };
}

/** Throws 403 unless the caller's account has one of [roles]. */
export function assertRole(user, roles) {
  if (roles.includes(user?.role)) return;
  throw new HttpError(
    403,
    roles.length === 1 && roles[0] === 'teacher'
      ? 'Only teacher accounts can do this.'
      : 'Your account type can’t do this.',
    'forbidden',
  );
}

// ───────── Sessions & refresh tokens (opaque, stored hashed, rotated on use) ─────────

const MAX_SESSIONS = 10; // oldest device is signed out beyond this

/** Starts a new session (one device) and returns its first refresh token. */
export async function startSession(userId, userAgent = '') {
  const token = crypto.randomBytes(48).toString('base64url');
  const { rows } = await query(
    `INSERT INTO refresh_tokens (user_id, token_hash, expires_at, user_agent)
     VALUES ($1, $2, now() + make_interval(days => $3), $4) RETURNING session_id`,
    [userId, sha256(token), config.refreshTtlDays, String(userAgent).slice(0, 300)],
  );
  await query(
    `DELETE FROM refresh_tokens WHERE user_id = $1 AND session_id IN (
       SELECT session_id FROM refresh_tokens WHERE user_id = $1
        ORDER BY last_used_at DESC OFFSET $2)`,
    [userId, MAX_SESSIONS],
  );
  return { token, sessionId: rows[0].session_id };
}

/**
 * Swaps [token] for a fresh one inside the same session. Returns
 * { userId, sessionId, token } or null when invalid / expired / already used.
 */
export async function rotateRefreshToken(token) {
  if (typeof token !== 'string' || token.length < 20) return null;
  const next = crypto.randomBytes(48).toString('base64url');
  const { rows } = await query(
    `UPDATE refresh_tokens
        SET token_hash = $2, last_used_at = now(),
            expires_at = now() + make_interval(days => $3)
      WHERE token_hash = $1 AND expires_at > now()
      RETURNING user_id, session_id`,
    [sha256(token), sha256(next), config.refreshTtlDays],
  );
  if (!rows[0]) return null;
  return { userId: rows[0].user_id, sessionId: rows[0].session_id, token: next };
}

export const revokeRefreshToken = (token) =>
  typeof token === 'string'
    ? query('DELETE FROM refresh_tokens WHERE token_hash = $1', [sha256(token)])
    : Promise.resolve();

export const revokeAllRefreshTokens = (userId, exceptSessionId = null) =>
  query(
    'DELETE FROM refresh_tokens WHERE user_id = $1 AND ($2::uuid IS NULL OR session_id <> $2)',
    [userId, exceptSessionId],
  );

export const revokeSession = (userId, sessionId) =>
  query('DELETE FROM refresh_tokens WHERE user_id = $1 AND session_id = $2', [userId, sessionId]);

export async function listSessions(userId) {
  const { rows } = await query(
    `SELECT session_id, user_agent, created_at, last_used_at FROM refresh_tokens
      WHERE user_id = $1 AND expires_at > now() ORDER BY last_used_at DESC`,
    [userId],
  );
  return rows;
}

export async function issueSession(userId, userAgent = '') {
  const { token, sessionId } = await startSession(userId, userAgent);
  return {
    accessToken: signAccessToken(userId, sessionId),
    refreshToken: token,
    expiresIn: config.accessTtlSeconds,
  };
}

// ───────── One-time codes ─────────

const codeHash = (userId, purpose, code) =>
  crypto.createHmac('sha256', config.jwtSecret).update(`${userId}:${purpose}:${code}`).digest('hex');

const RESEND_COOLDOWN_SECONDS = 30;

/**
 * Creates a fresh 6-digit code, replacing older ones. Returns the plain code.
 * Within the resend cooldown it throws 429, or with [reuseRecent] returns null when the code
 * sent moments ago is still usable (a second tap on "Create account" shouldn't fail).
 */
export async function createOtp(userId, purpose, { reuseRecent = false } = {}) {
  const { rows } = await query(
    `SELECT extract(epoch FROM now() - created_at) AS age,
            expires_at > now() AND attempts < $3 AS usable
       FROM otp_codes WHERE user_id = $1 AND purpose = $2
      ORDER BY created_at DESC LIMIT 1`,
    [userId, purpose, config.otpMaxAttempts],
  );
  const age = rows[0]?.age;
  if (age !== null && age !== undefined && Number(age) < RESEND_COOLDOWN_SECONDS) {
    if (reuseRecent && rows[0].usable) return null;
    const wait = Math.ceil(RESEND_COOLDOWN_SECONDS - Number(age));
    throw new HttpError(429, `Please wait ${wait}s before requesting another code.`, 'too_many_requests');
  }
  const code = String(crypto.randomInt(0, 1_000_000)).padStart(6, '0');
  await query('DELETE FROM otp_codes WHERE user_id = $1 AND purpose = $2', [userId, purpose]);
  await query(
    `INSERT INTO otp_codes (user_id, purpose, code_hash, expires_at)
     VALUES ($1, $2, $3, now() + make_interval(mins => $4))`,
    [userId, purpose, codeHash(userId, purpose, code), config.otpTtlMinutes],
  );
  return code;
}

/** Drops a code that could not be delivered, so it doesn't hold up the next request. */
export const discardOtp = (userId, purpose) =>
  query('DELETE FROM otp_codes WHERE user_id = $1 AND purpose = $2', [userId, purpose]);

/** Returns true when [code] matches; burns an attempt otherwise. */
export async function checkOtp(userId, purpose, code) {
  const { rows } = await query(
    `SELECT id, code_hash, attempts FROM otp_codes
      WHERE user_id = $1 AND purpose = $2 AND expires_at > now()
      ORDER BY created_at DESC LIMIT 1`,
    [userId, purpose],
  );
  const row = rows[0];
  if (!row || row.attempts >= config.otpMaxAttempts) return false;
  const expected = Buffer.from(row.code_hash, 'hex');
  const actual = Buffer.from(codeHash(userId, purpose, code), 'hex');
  if (crypto.timingSafeEqual(expected, actual)) {
    await query('DELETE FROM otp_codes WHERE user_id = $1 AND purpose = $2', [userId, purpose]);
    return true;
  }
  await query('UPDATE otp_codes SET attempts = attempts + 1 WHERE id = $1', [row.id]);
  return false;
}

// ───────── Password reset tokens ─────────

// The last characters of the password hash are baked in, so a reset token
// stops working as soon as the password changes (single use).
const passwordStamp = (hash) => sha256(hash ?? '').slice(0, 16);

export function signResetToken(user) {
  return jwt.sign({ typ: 'reset', pv: passwordStamp(user.password_hash) }, config.jwtSecret, {
    subject: user.id,
    expiresIn: 15 * 60,
    algorithm: 'HS256',
  });
}

/** Returns the user id, or throws when the token is invalid, expired or used. */
export async function redeemResetToken(token) {
  let payload;
  try {
    payload = jwt.verify(token, config.jwtSecret, { algorithms: ['HS256'] });
  } catch {
    throw unauthorized('This reset link has expired. Start again.', 'reset_expired');
  }
  if (payload.typ !== 'reset') throw unauthorized('Invalid reset token.', 'reset_expired');
  const { rows } = await query('SELECT id, password_hash FROM users WHERE id = $1', [payload.sub]);
  const user = rows[0];
  if (!user || passwordStamp(user.password_hash) !== payload.pv) {
    throw unauthorized('This reset link has already been used.', 'reset_expired');
  }
  return user.id;
}
