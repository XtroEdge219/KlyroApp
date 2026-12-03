import { Router } from 'express';
import rateLimit, { ipKeyGenerator } from 'express-rate-limit';
import { verifyNotification, verifyRenewalInfo, verifyTransaction } from '../apple.js';
import { config } from '../config.js';
import { badRequest, HttpError, unauthorized } from '../http.js';
import { getStripe } from '../stripe.js';
import {
  billingPortalUrl,
  confirmCheckout,
  handleStripeEvent,
  setStripeAutoRenew,
  startCheckout,
} from '../stripeBilling.js';
import {
  applyClientTransactions,
  applyNotification,
  cancelTrial,
  getView,
  releaseGeneration,
  reserveGeneration,
  startTrial,
} from '../subscriptions.js';
import { findById } from '../users.js';

export const subscriptionRouter = Router();
export const appleWebhookRouter = Router();
export const stripeWebhookRouter = Router();
export const billingPageRouter = Router();

const limiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 120,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  keyGenerator: (req) => req.userId ?? ipKeyGenerator(req.ip),
  message: { error: { message: 'Too many requests. Try again shortly.', code: 'rate_limited' } },
});

async function account(req) {
  const user = await findById(req.userId);
  if (!user) throw unauthorized('Your account no longer exists.');
  return user;
}

// GET /api/subscription — plan, trial, usage and limits (the app gates features on this).
subscriptionRouter.get('/', async (req, res) => {
  const user = await account(req);
  res.json(await getView(user.id, user.email));
});

// POST /api/subscription/trial — start the 7-day trial (once per person).
subscriptionRouter.post('/trial', limiter, async (req, res) => {
  const user = await account(req);
  res.status(201).json(await startTrial(user.id, user.email));
});

// POST /api/subscription/trial/cancel — end the trial now.
subscriptionRouter.post('/trial/cancel', limiter, async (req, res) => {
  const user = await account(req);
  res.json(await cancelTrial(user.id, user.email));
});

// POST /api/subscription/apple/verify { signedTransaction, signedRenewalInfo? }
subscriptionRouter.post('/apple/verify', limiter, async (req, res) => {
  const user = await account(req);
  const { signedTransaction, signedRenewalInfo } = req.body;
  const txn = await verifyTransaction(signedTransaction);
  const renewals = signedRenewalInfo ? [await verifyRenewalInfo(signedRenewalInfo)] : [];
  res.json(await applyClientTransactions(user.id, user.email, [txn], renewals));
});

// POST /api/subscription/apple/restore { signedTransactions: [...] }
subscriptionRouter.post('/apple/restore', limiter, async (req, res) => {
  const user = await account(req);
  const { signedTransactions } = req.body;
  if (!Array.isArray(signedTransactions) || signedTransactions.length > 25) {
    throw badRequest('Send the purchases to restore.', 'invalid_field');
  }
  const txns = [];
  for (const jws of signedTransactions) txns.push(await verifyTransaction(jws));
  res.json(await applyClientTransactions(user.id, user.email, txns));
});

const origin = (req) => `${req.protocol}://${req.get('host')}`;

// POST /api/subscription/stripe/checkout { plan: 'pro'|'max', billing: 'monthly'|'yearly', returnUrl? }
// → { url } to send the person to (new subscriber) or { updated: true, ...view } (plan switched).
subscriptionRouter.post('/stripe/checkout', limiter, async (req, res) => {
  const user = await account(req);
  const { plan, billing, returnUrl } = req.body;
  const out = await startCheckout(user, { plan, billing, returnUrl, fallbackBase: origin(req) });
  res.status(out.updated ? 200 : 201).json(out.updated ? { updated: true, ...out.view } : out);
});

// POST /api/subscription/stripe/confirm { sessionId } — after returning from Stripe Checkout.
subscriptionRouter.post('/stripe/confirm', limiter, async (req, res) => {
  const user = await account(req);
  res.json(await confirmCheckout(user, req.body.sessionId));
});

// POST /api/subscription/stripe/cancel | /resume — stop or restart renewal of a card subscription.
subscriptionRouter.post('/stripe/cancel', limiter, async (req, res) => {
  res.json(await setStripeAutoRenew(await account(req), false));
});
subscriptionRouter.post('/stripe/resume', limiter, async (req, res) => {
  res.json(await setStripeAutoRenew(await account(req), true));
});

// POST /api/subscription/stripe/portal { returnUrl? } → { url } of Stripe's card/invoice page.
subscriptionRouter.post('/stripe/portal', limiter, async (req, res) => {
  const user = await account(req);
  res.json({ url: await billingPortalUrl(user, req.body.returnUrl, origin(req)) });
});

// POST /api/subscription/usage/reserve { questionCount, difficulty, files: [{kind, bytes}], regenerate? }
subscriptionRouter.post('/usage/reserve', limiter, async (req, res) => {
  const { questionCount, difficulty, files, regenerate } = req.body;
  res.status(201).json(await reserveGeneration(req.userId, { questionCount, difficulty, files, regenerate }));
});

// POST /api/subscription/usage/:id/release — the quiz failed; give the generation back.
subscriptionRouter.post('/usage/:id/release', async (req, res) => {
  res.json({ released: await releaseGeneration(req.userId, req.params.id) });
});

// POST /api/apple/notifications — App Store Server Notifications V2 (no bearer token;
// authenticity comes from Apple's signature, checked against Apple's root certificates).
appleWebhookRouter.post('/notifications', async (req, res) => {
  const decoded = await verifyNotification(req.body.signedPayload);
  const data = decoded.data;
  let txn = null;
  let renewal = null;
  if (data?.signedTransactionInfo) txn = await verifyTransaction(data.signedTransactionInfo);
  if (data?.signedRenewalInfo) renewal = await verifyRenewalInfo(data.signedRenewalInfo);
  const result = await applyNotification(decoded, txn, renewal);
  res.json({ ok: true, ...result });
});

// POST /api/stripe/webhook — Stripe events. Mounted with a raw body (see app.js): the signature
// covers the exact bytes Stripe sent.
stripeWebhookRouter.post('/webhook', async (req, res) => {
  if (!config.stripe.webhookSecret) {
    throw new HttpError(503, 'Stripe webhooks are not configured.', 'payments_unavailable');
  }
  let event;
  try {
    event = getStripe().webhooks.constructEvent(
      req.body,
      req.get('stripe-signature') ?? '',
      config.stripe.webhookSecret,
    );
  } catch {
    throw badRequest('Invalid signature.', 'invalid_signature');
  }
  res.json({ ok: true, ...(await handleStripeEvent(event)) });
});

// GET /billing/return — where Stripe sends people when the app has no page of its own
// (a native app, or a web app that did not say where to come back to).
billingPageRouter.get('/return', (req, res) => {
  const ok = req.query.checkout === 'success';
  const title = ok ? 'Payment received' : 'Checkout cancelled';
  const body = ok
    ? 'Thank you! Go back to the StudyBuddy app — your plan unlocks as soon as it opens.'
    : 'No charge was made. You can close this page and choose a plan again in the StudyBuddy app.';
  res
    .status(200)
    .type('html')
    .send(
      `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title} · StudyBuddy</title><style>body{font:16px/1.5 system-ui,sans-serif;margin:0;min-height:100vh;display:grid;place-items:center;background:#f0fdf4;color:#111827}main{max-width:420px;padding:32px;text-align:center}h1{font-size:24px;margin:0 0 8px}p{color:#4b5563;margin:0}</style></head><body><main><h1>${title}</h1><p>${body}</p></main></body></html>`,
    );
});
