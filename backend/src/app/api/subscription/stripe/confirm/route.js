import { route } from '@/lib/route.js';
import { confirmCheckout } from '@/lib/stripeBilling.js';
import { account, subscriptionLimit } from '../../_shared.js';

export const dynamic = 'force-dynamic';

// POST /api/subscription/stripe/confirm { sessionId } — after returning from Stripe Checkout.
export const POST = route({ auth: 'user', limits: subscriptionLimit }, async (ctx) => {
  const user = await account(ctx);
  return confirmCheckout(user, ctx.body.sessionId);
});
