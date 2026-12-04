import { route } from '@/lib/route.js';
import { getView } from '@/lib/subscriptions.js';
import { account } from './_shared.js';

export const dynamic = 'force-dynamic';

// GET /api/subscription — plan, trial, usage and limits (the app gates features on this).
export const GET = route({ auth: 'user' }, async (ctx) => {
  const user = await account(ctx);
  return getView(user.id, user.email);
});
