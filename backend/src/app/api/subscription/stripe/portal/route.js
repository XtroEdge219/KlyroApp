import { route } from '@/lib/route.js';
import { billingPortalUrl } from '@/lib/stripeBilling.js';
import { account, origin, subscriptionLimit } from '../../_shared.js';

export const dynamic = 'force-dynamic';

// POST /api/subscription/stripe/portal { returnUrl? } → { url } of Stripe's card/invoice page.
export const POST = route({ auth: 'user', limits: subscriptionLimit }, async (ctx) => {
  const user = await account(ctx);
  return { url: await billingPortalUrl(user, ctx.body.returnUrl, origin(ctx.req)) };
});
