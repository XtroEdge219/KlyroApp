import { capabilitiesOf } from '@/lib/aiAccess.js';
import { query } from '@/lib/db.js';
import { badRequest, notFound, unauthorized } from '@/lib/http.js';
import { route } from '@/lib/route.js';
import { verifyPassword } from '@/lib/security.js';
import { cancelStripeForUser } from '@/lib/stripeBilling.js';
import { findById, publicUser, updateProfile } from '@/lib/users.js';

export const dynamic = 'force-dynamic';

// GET /api/me
export const GET = route({}, async ({ userId }) => {
  const user = await findById(userId);
  if (!user) throw unauthorized('Your account no longer exists.');
  return { user: publicUser(user), capabilities: await capabilitiesOf(user.id) };
});

// PATCH /api/me — partial profile / settings update.
export const PATCH = route({}, async ({ userId, user: caller, body }) => {
  const user = await updateProfile(userId, body ?? {}, caller.role);
  if (!user) throw unauthorized('Your account no longer exists.');
  return { user: publicUser(user) };
});

// DELETE /api/me — removes the account and everything it owns.
export const DELETE = route({}, async ({ userId, body }) => {
  const user = await findById(userId);
  if (!user) throw notFound();
  if (user.password_hash) {
    if (!body?.password) throw badRequest('Enter your password to delete the account.', 'invalid_field');
    if (!(await verifyPassword(String(body.password), user.password_hash))) {
      throw unauthorized('Incorrect password.', 'invalid_credentials');
    }
  } else if (String(body?.confirmEmail ?? '').trim().toLowerCase() !== user.email.toLowerCase()) {
    // Google-only accounts have no password: typing the account email is the confirmation.
    throw badRequest('Type your account email to delete the account.', 'invalid_field');
  }
  await cancelStripeForUser(user.id); // stop card billing before the row that links it is gone
  await query('DELETE FROM users WHERE id = $1', [user.id]); // cascades to all data
  return { ok: true };
});
