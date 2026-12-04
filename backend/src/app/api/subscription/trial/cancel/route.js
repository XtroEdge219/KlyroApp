import { route } from '@/lib/route.js';
import { cancelTrial } from '@/lib/subscriptions.js';
import { account, subscriptionLimit } from '../../_shared.js';

export const dynamic = 'force-dynamic';

// POST /api/subscription/trial/cancel — end the trial now.
export const POST = route({ auth: 'user', limits: subscriptionLimit }, async (ctx) => {
  const user = await account(ctx);
  return cancelTrial(user.id, user.email);
});
