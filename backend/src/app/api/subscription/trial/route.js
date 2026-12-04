import { json, route } from '@/lib/route.js';
import { startTrial } from '@/lib/subscriptions.js';
import { account, subscriptionLimit } from '../_shared.js';

export const dynamic = 'force-dynamic';

// POST /api/subscription/trial — start the 7-day trial (once per person).
export const POST = route({ auth: 'user', limits: subscriptionLimit }, async (ctx) => {
  const user = await account(ctx);
  return json(await startTrial(user.id, user.email), 201);
});
