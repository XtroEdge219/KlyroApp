import { route } from '@/lib/route.js';
import { setStripeAutoRenew } from '@/lib/stripeBilling.js';
import { account, subscriptionLimit } from '../../_shared.js';

export const dynamic = 'force-dynamic';

// POST /api/subscription/stripe/cancel — stop or restart renewal of a card subscription.
export const POST = route({ auth: 'user', limits: subscriptionLimit }, async (ctx) =>
  setStripeAutoRenew(await account(ctx), false),
);
