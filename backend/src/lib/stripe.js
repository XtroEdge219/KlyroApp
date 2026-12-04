// Stripe client access. Kept tiny and dependency-free of the rest of the app so any module
// can ask "are card payments on?" without import cycles; tests swap in a fake client.
import Stripe from 'stripe';
import { config } from './config.js';
import { HttpError } from './http.js';

let client;

export const stripeEnabled = () => Boolean(client || config.stripe.secretKey);

export function getStripe() {
  if (client) return client;
  if (!config.stripe.secretKey) {
    throw new HttpError(503, 'Card payments are not set up yet.', 'payments_unavailable');
  }
  client = new Stripe(config.stripe.secretKey, { maxNetworkRetries: 2, timeout: 20_000 });
  return client;
}

/** Test hook: use a fake client (pass undefined to go back to the real one). */
export function setStripeClient(fake) {
  client = fake;
}

/** Runs a Stripe call and turns provider failures into a message that is safe to show. */
export async function stripeCall(fn) {
  try {
    return await fn(getStripe());
  } catch (e) {
    if (e instanceof HttpError) throw e;
    const type = String(e?.type ?? '');
    if (type.startsWith('Stripe') || e?.rawType) {
      if (type === 'StripeCardError') throw new HttpError(402, e.message, 'card_declined');
      console.error('[stripe]', type, e?.message);
      throw new HttpError(
        502,
        'The payment provider could not complete that. Try again shortly.',
        'payments_error',
      );
    }
    throw e;
  }
}
