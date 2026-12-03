import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { config } from '../config.js';
import { query } from '../db.js';
import {
  badRequest,
  cleanCode,
  cleanEmail,
  cleanPassword,
  cleanText,
  HttpError,
  suspended,
  unauthorized,
} from '../http.js';
import { verifyAppleIdentityToken } from '../appleSignIn.js';
import { verifyGoogleIdToken } from '../google.js';
import { exposeDevCodes, sendCodeEmail } from '../mailer.js';
import {
  checkOtp,
  createOtp,
  hashPassword,
  issueSession,
  rotateRefreshToken,
  signAccessToken,
  redeemResetToken,
  revokeAllRefreshTokens,
  revokeRefreshToken,
  signResetToken,
  verifyPassword,
} from '../security.js';
import { cleanRole, findByAppleSub, findByEmail, findByGoogleSub, findById, publicUser } from '../users.js';

export const authRouter = Router();

authRouter.use(
  rateLimit({
    windowMs: 15 * 60 * 1000,
    limit: Number(process.env.AUTH_RATE_LIMIT) || 60, // tests raise it: one process signs up far more than 60 accounts
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: { error: { message: 'Too many attempts. Try again in a few minutes.', code: 'rate_limited' } },
  }),
);

/** Creates and emails a code; returns `{ devCode }` only when running locally without SMTP. */
async function deliverCode(user, purpose) {
  const code = await createOtp(user.id, purpose);
  await sendCodeEmail(user.email, { code, purpose });
  return exposeDevCodes ? { devCode: code } : {};
}

async function sessionFor(userRow, req) {
  // Checked here (after the caller proved who they are), so the status isn't leaked to guessers.
  if (userRow.suspended_at) throw suspended();
  return {
    user: publicUser(userRow),
    ...(await issueSession(userRow.id, req.get('user-agent') ?? '')),
  };
}

const MAX_FAILED_LOGINS = 8;
const LOCK_MINUTES = 15;

// POST /auth/register — creates (or restarts) an unverified account and sends a code.
authRouter.post('/register', async (req, res) => {
  const email = cleanEmail(req.body.email);
  const password = cleanPassword(req.body.password);
  const name = cleanText(req.body.name, 'Name', { max: 120, required: true });
  const role = cleanRole(req.body.role ?? 'student');

  const existing = await findByEmail(email);
  if (existing?.email_verified) {
    throw new HttpError(409, 'An account with this email already exists. Sign in instead.', 'email_taken');
  }

  const passwordHash = await hashPassword(password);
  let user;
  if (existing) {
    // Abandoned sign-up: let the owner of the address start over.
    const { rows } = await query(
      `UPDATE users SET name = $2, role = $3, password_hash = $4, updated_at = now()
        WHERE id = $1 RETURNING *`,
      [existing.id, name, role, passwordHash],
    );
    user = rows[0];
  } else {
    const { rows } = await query(
      `INSERT INTO users (email, password_hash, name, role) VALUES ($1, $2, $3, $4) RETURNING *`,
      [email, passwordHash, name, role],
    );
    user = rows[0];
  }
  const extra = await deliverCode(user, 'verify_email');
  res.status(201).json({ email, ...extra });
});

// POST /auth/verify-email — confirms the code and signs the user in.
authRouter.post('/verify-email', async (req, res) => {
  const email = cleanEmail(req.body.email);
  const code = cleanCode(req.body.code);
  const user = await findByEmail(email);
  if (!user || !(await checkOtp(user.id, 'verify_email', code))) {
    throw badRequest('That code is incorrect or has expired.', 'invalid_code');
  }
  const { rows } = await query(
    'UPDATE users SET email_verified = true, updated_at = now() WHERE id = $1 RETURNING *',
    [user.id],
  );
  res.json(await sessionFor(rows[0], req));
});

// POST /auth/resend — sends a new code for sign-up or password reset.
authRouter.post('/resend', async (req, res) => {
  const email = cleanEmail(req.body.email);
  const purpose = req.body.purpose === 'reset_password' ? 'reset_password' : 'verify_email';
  const user = await findByEmail(email);
  // Same answer whether or not the account exists.
  const eligible = user && (purpose === 'verify_email' ? !user.email_verified : user.email_verified);
  const extra = eligible ? await deliverCode(user, purpose) : {};
  res.json({ ok: true, ...extra });
});

// POST /auth/login
authRouter.post('/login', async (req, res) => {
  const email = cleanEmail(req.body.email);
  const password = typeof req.body.password === 'string' ? req.body.password : '';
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
    return res.status(403).json({
      error: { message: 'Verify your email to continue. We sent you a new code.', code: 'email_not_verified' },
      email,
      ...extra,
    });
  }
  res.json(await sessionFor(user, req));
});

// Shared by Google and Apple sign-in. `identity` is what the provider vouched for:
//   1. known provider account → sign in
//   2. verified email matches an existing account → link it, sign in
//   3. brand-new address → needs `role`; without it answers 409 `role_required`
//      (with the email/name the provider shared) so the app can ask, then call again.
// `column` is a trusted constant, never request input.
const PROVIDERS = {
  google: { column: 'google_sub', label: 'Google', find: findByGoogleSub },
  apple: { column: 'apple_sub', label: 'Apple', find: findByAppleSub },
};

async function socialSignIn(req, res, provider, identity) {
  const { column, label, find } = PROVIDERS[provider];
  const role = req.body.role === undefined ? null : cleanRole(req.body.role);

  let user = await find(identity.sub);
  if (!user) {
    if (!identity.email) {
      throw unauthorized(`${label} didn’t share an email address for this account.`, `${provider}_invalid_token`);
    }
    const existing = await findByEmail(identity.email);
    if (existing) {
      if (existing[column]) {
        throw new HttpError(409, `This email is already linked to a different ${label} account.`, `${provider}_conflict`);
      }
      // The provider vouches for the address, so it counts as verified. A password set on a
      // still-unverified sign-up could belong to someone who doesn't own the address: drop it.
      const { rows } = await query(
        `UPDATE users SET ${column} = $2, email_verified = true,
                password_hash = CASE WHEN email_verified THEN password_hash ELSE NULL END,
                updated_at = now()
          WHERE id = $1 RETURNING *`,
        [existing.id, identity.sub],
      );
      user = rows[0];
    } else {
      if (!role) {
        return res.status(409).json({
          error: { message: `No StudyBuddy account uses this ${label} address yet.`, code: 'role_required' },
          email: identity.email,
          name: identity.name,
        });
      }
      const name = cleanText(identity.name || identity.email.split('@')[0], 'Name', { max: 120 }) || 'Student';
      try {
        const { rows } = await query(
          `INSERT INTO users (email, password_hash, name, role, email_verified, ${column})
           VALUES ($1, NULL, $2, $3, true, $4) RETURNING *`,
          [identity.email, name, role, identity.sub],
        );
        user = rows[0];
      } catch (e) {
        if (e?.code !== '23505') throw e;
        // Two taps raced: the other request created the account first.
        user = await find(identity.sub);
        if (!user) throw e;
      }
    }
  }
  res.json(await sessionFor(user, req));
}

// POST /auth/google — signs in with a Google ID token obtained by the app.
authRouter.post('/google', async (req, res) => {
  await socialSignIn(req, res, 'google', await verifyGoogleIdToken(req.body.idToken));
});

// POST /auth/apple — { identityToken, nonce, name?, role? } from Sign in with Apple.
// Apple shares the person's name only on the very first sign-in, so the app passes it along.
authRouter.post('/apple', async (req, res) => {
  const identity = await verifyAppleIdentityToken({
    identityToken: req.body.identityToken,
    nonce: req.body.nonce,
    name: req.body.name,
  });
  await socialSignIn(req, res, 'apple', identity);
});

// POST /auth/forgot — always answers ok so addresses can't be probed.
authRouter.post('/forgot', async (req, res) => {
  const email = cleanEmail(req.body.email);
  const user = await findByEmail(email);
  const extra = user?.email_verified ? await deliverCode(user, 'reset_password') : {};
  res.json({ ok: true, ...extra });
});

// POST /auth/verify-reset — trades a valid code for a short-lived reset token.
authRouter.post('/verify-reset', async (req, res) => {
  const email = cleanEmail(req.body.email);
  const code = cleanCode(req.body.code);
  const user = await findByEmail(email);
  if (!user || !(await checkOtp(user.id, 'reset_password', code))) {
    throw badRequest('That code is incorrect or has expired.', 'invalid_code');
  }
  res.json({ resetToken: signResetToken(user) });
});

// POST /auth/reset — sets a new password and signs out every device.
authRouter.post('/reset', async (req, res) => {
  const password = cleanPassword(req.body.password, 'New password');
  const userId = await redeemResetToken(req.body.resetToken);
  await query(
    `UPDATE users SET password_hash = $2, email_verified = true, failed_logins = 0,
            locked_until = NULL, updated_at = now() WHERE id = $1`,
    [userId, await hashPassword(password)],
  );
  await revokeAllRefreshTokens(userId);
  res.json({ ok: true });
});

// POST /auth/refresh — rotates the refresh token.
authRouter.post('/refresh', async (req, res) => {
  const rotated = await rotateRefreshToken(req.body.refreshToken);
  const user = rotated ? await findById(rotated.userId) : null;
  if (!user || user.suspended_at) throw unauthorized('Your session has expired. Sign in again.', 'session_expired');
  res.json({
    user: publicUser(user),
    accessToken: signAccessToken(user.id, rotated.sessionId),
    refreshToken: rotated.token,
    expiresIn: config.accessTtlSeconds,
  });
});

// POST /auth/logout
authRouter.post('/logout', async (req, res) => {
  await revokeRefreshToken(req.body?.refreshToken);
  res.json({ ok: true });
});
