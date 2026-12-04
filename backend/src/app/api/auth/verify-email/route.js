import { authLimit, sessionFor } from '@/lib/authFlow.js';
import { query } from '@/lib/db.js';
import { badRequest, cleanCode, cleanEmail } from '@/lib/http.js';
import { route } from '@/lib/route.js';
import { checkOtp } from '@/lib/security.js';
import { findByEmail } from '@/lib/users.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/verify-email — confirms the code and signs the user in.
export const POST = route({ auth: false, limits: [authLimit] }, async ({ body, userAgent }) => {
  const email = cleanEmail(body.email);
  const code = cleanCode(body.code);
  const user = await findByEmail(email);
  if (!user || !(await checkOtp(user.id, 'verify_email', code))) {
    throw badRequest('That code is incorrect or has expired.', 'invalid_code');
  }
  const { rows } = await query(
    'UPDATE users SET email_verified = true, updated_at = now() WHERE id = $1 RETURNING *',
    [user.id],
  );
  return sessionFor(rows[0], userAgent);
});
