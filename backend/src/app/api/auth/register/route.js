import { authLimit, deliverCode } from '@/lib/authFlow.js';
import { query } from '@/lib/db.js';
import { cleanEmail, cleanPassword, cleanText, HttpError } from '@/lib/http.js';
import { assertMailAvailable } from '@/lib/mailer.js';
import { json, route } from '@/lib/route.js';
import { hashPassword } from '@/lib/security.js';
import { cleanRole, findByEmail } from '@/lib/users.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/register — creates (or restarts) an unverified account and sends a code.
export const POST = route({ auth: false, limits: [authLimit] }, async ({ body }) => {
  const email = cleanEmail(body.email);
  const password = cleanPassword(body.password);
  const name = cleanText(body.name, 'Name', { max: 120, required: true });
  const role = cleanRole(body.role ?? 'student');

  const existing = await findByEmail(email);
  if (existing?.email_verified) {
    throw new HttpError(409, 'An account with this email already exists. Sign in instead.', 'email_taken');
  }
  assertMailAvailable();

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
  // A repeated tap (or coming back from the code screen) keeps the code that was just sent.
  const extra = await deliverCode(user, 'verify_email', { reuseRecent: true });
  return json({ email, ...extra }, 201);
});
