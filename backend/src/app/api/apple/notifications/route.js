import { verifyNotification, verifyRenewalInfo, verifyTransaction } from '@/lib/apple.js';
import { route } from '@/lib/route.js';
import { applyNotification } from '@/lib/subscriptions.js';

export const dynamic = 'force-dynamic';

// POST /api/apple/notifications — App Store Server Notifications V2 (no bearer token;
// authenticity comes from Apple's signature, checked against Apple's root certificates).
// Like the Express version it has no request limit of its own.
export const POST = route({ auth: false }, async ({ body }) => {
  const decoded = await verifyNotification(body.signedPayload);
  const data = decoded.data;
  let txn = null;
  let renewal = null;
  if (data?.signedTransactionInfo) txn = await verifyTransaction(data.signedTransactionInfo);
  if (data?.signedRenewalInfo) renewal = await verifyRenewalInfo(data.signedRenewalInfo);
  const result = await applyNotification(decoded, txn, renewal);
  return { ok: true, ...result };
});
