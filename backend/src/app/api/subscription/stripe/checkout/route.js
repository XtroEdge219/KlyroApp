import { json, route } from '@/lib/route.js';
import { startCheckout } from '@/lib/stripeBilling.js';
import { account, origin, subscriptionLimit } from '../../_shared.js';

export const dynamic = 'force-dynamic';

// POST /api/subscription/stripe/checkout { plan: 'pro'|'max', billing: 'monthly'|'yearly', returnUrl? }
// → { url } to send the person to (new subscriber) or { updated: true, ...view } (plan switched).
export const POST = route({ auth: 'user', limits: subscriptionLimit }, async (ctx) => {
  const user = await account(ctx);
  const { plan, billing, returnUrl } = ctx.body;
  const out = await startCheckout(user, { plan, billing, returnUrl, fallbackBase: origin(ctx.req) });
  return out.updated ? json({ updated: true, ...out.view }, 200) : json(out, 201);
});
