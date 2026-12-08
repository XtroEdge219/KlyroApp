import { authLimit, deliverCode } from '@/lib/authFlow.js';
import { cleanEmail } from '@/lib/http.js';
import { assertMailAvailable } from '@/lib/mailer.js';
import { route } from '@/lib/route.js';
import { findByEmail } from '@/lib/users.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/resend — sends a new code for sign-up or password reset.
export const POST = route({ auth: false, limits: [authLimit] }, async ({ body }) => {
  const email = cleanEmail(body.email);
  assertMailAvailable(); // before the lookup, so the answer doesn't reveal whether the account exists
  const purpose = body.purpose === 'reset_password' ? 'reset_password' : 'verify_email';
  const user = await findByEmail(email);
  // Same answer whether or not the account exists.
  const eligible = user && (purpose === 'verify_email' ? !user.email_verified : user.email_verified);
  const extra = eligible ? await deliverCode(user, purpose) : {};
  return { ok: true, ...extra };
});
