import { verifyRenewalInfo, verifyTransaction } from '@/lib/apple.js';
import { route } from '@/lib/route.js';
import { applyClientTransactions } from '@/lib/subscriptions.js';
import { account, subscriptionLimit } from '../../_shared.js';

export const dynamic = 'force-dynamic';

// POST /api/subscription/apple/verify { signedTransaction, signedRenewalInfo? }
export const POST = route({ auth: 'user', limits: subscriptionLimit }, async (ctx) => {
  const user = await account(ctx);
  const { signedTransaction, signedRenewalInfo } = ctx.body;
  const txn = await verifyTransaction(signedTransaction);
  const renewals = signedRenewalInfo ? [await verifyRenewalInfo(signedRenewalInfo)] : [];
  return applyClientTransactions(user.id, user.email, [txn], renewals);
});
