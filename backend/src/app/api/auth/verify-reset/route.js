import { authLimit } from '@/lib/authFlow.js';
import { badRequest, cleanCode, cleanEmail } from '@/lib/http.js';
import { route } from '@/lib/route.js';
import { checkOtp, signResetToken } from '@/lib/security.js';
import { findByEmail } from '@/lib/users.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/verify-reset — trades a valid code for a short-lived reset token.
export const POST = route({ auth: false, limits: [authLimit] }, async ({ body }) => {
  const email = cleanEmail(body.email);
  const code = cleanCode(body.code);
  const user = await findByEmail(email);
  if (!user || !(await checkOtp(user.id, 'reset_password', code))) {
    throw badRequest('That code is incorrect or has expired.', 'invalid_code');
  }
  return { resetToken: signResetToken(user) };
});
