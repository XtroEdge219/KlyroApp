import { config } from './config.js';
import { query } from './db.js';
import { cleanText, HttpError, suspended, unauthorized } from './http.js';
import { assertMailAvailable, exposeDevCodes, sendCodeEmail } from './mailer.js';
import { createOtp, discardOtp, issueSession } from './security.js';
import { cleanRole, findByAppleSub, findByEmail, findByGoogleSub, publicUser } from './users.js';

// Logic shared by the /api/auth routes: code delivery, session creation, social sign-in.

export const MAX_FAILED_LOGINS = 8;
export const LOCK_MINUTES = 15;

/** Same limit for every /api/auth endpoint: per IP per 15 minutes. */
export const authLimit = {
  key: (ctx) => `auth:${ctx.ip}`,
  limit: config.authRateLimit,
  windowSeconds: 15 * 60,
  message: 'Too many attempts. Try again in a few minutes.',
};

/**
 * Creates and emails a code; returns `{ devCode }` only when running locally without SMTP.
 * With [reuseRecent], a code sent within the cooldown is kept instead (`{ alreadySent: true }`).
 * A code that fails to send is discarded, so retrying isn't blocked by the cooldown.
 */
export async function deliverCode(user, purpose, { reuseRecent = false } = {}) {
  assertMailAvailable();
  const code = await createOtp(user.id, purpose, { reuseRecent });
  if (code === null) return { alreadySent: true };
  try {
    await sendCodeEmail(user.email, { code, purpose });
  } catch (e) {
    await discardOtp(user.id, purpose).catch(() => {});
    throw e;
  }
  return exposeDevCodes ? { devCode: code } : {};
}

export async function sessionFor(userRow, userAgent) {
  // Checked here (after the caller proved who they are), so the status isn't leaked to guessers.
  if (userRow.suspended_at) throw suspended();
  return { user: publicUser(userRow), ...(await issueSession(userRow.id, userAgent ?? '')) };
}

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

/** Returns `{ status, data }`: the session, or a 409 asking the app for a role. */
export async function socialSignIn({ body, userAgent }, provider, identity) {
  const { column, label, find } = PROVIDERS[provider];
  const role = body.role === undefined ? null : cleanRole(body.role);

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
        return {
          status: 409,
          data: {
            error: { message: `No StudyBuddy account uses this ${label} address yet.`, code: 'role_required' },
            email: identity.email,
            name: identity.name,
          },
        };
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
  return { status: 200, data: await sessionFor(user, userAgent) };
}
