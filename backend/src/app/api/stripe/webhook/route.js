import { config } from '@/lib/config.js';
import { badRequest, HttpError } from '@/lib/http.js';
import { route } from '@/lib/route.js';
import { getStripe } from '@/lib/stripe.js';
import { handleStripeEvent } from '@/lib/stripeBilling.js';

export const dynamic = 'force-dynamic';

// POST /api/stripe/webhook — Stripe events. The signature covers the exact bytes Stripe sent,
// so the body is read raw and never re-serialised.
export const POST = route({ auth: false, body: 'raw', maxBody: 1024 * 1024 }, async ({ req, raw }) => {
  if (!config.stripe.webhookSecret) {
    throw new HttpError(503, 'Stripe webhooks are not configured.', 'payments_unavailable');
  }
  let event;
  try {
    event = getStripe().webhooks.constructEvent(raw, req.headers.get('stripe-signature') ?? '', config.stripe.webhookSecret);
  } catch {
    throw badRequest('Invalid signature.', 'invalid_signature');
  }
  return { ok: true, ...(await handleStripeEvent(event)) };
});
