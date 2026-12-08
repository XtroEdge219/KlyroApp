import { authLimit, deliverCode } from '@/lib/authFlow.js';
import { cleanEmail } from '@/lib/http.js';
import { assertMailAvailable } from '@/lib/mailer.js';
import { route } from '@/lib/route.js';
import { findByEmail } from '@/lib/users.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/forgot — always answers ok so addresses can't be probed.
export const POST = route({ auth: false, limits: [authLimit] }, async ({ body }) => {
  const email = cleanEmail(body.email);
  assertMailAvailable(); // before the lookup, so the answer doesn't reveal whether the account exists
  const user = await findByEmail(email);
  const extra = user?.email_verified ? await deliverCode(user, 'reset_password', { reuseRecent: true }) : {};
  return { ok: true, ...extra };
});
