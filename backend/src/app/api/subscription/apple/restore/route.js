import { verifyTransaction } from '@/lib/apple.js';
import { badRequest } from '@/lib/http.js';
import { route } from '@/lib/route.js';
import { applyClientTransactions } from '@/lib/subscriptions.js';
import { account, subscriptionLimit } from '../../_shared.js';

export const dynamic = 'force-dynamic';

// POST /api/subscription/apple/restore { signedTransactions: [...] }
export const POST = route({ auth: 'user', limits: subscriptionLimit }, async (ctx) => {
  const user = await account(ctx);
  const { signedTransactions } = ctx.body;
  if (!Array.isArray(signedTransactions) || signedTransactions.length > 25) {
    throw badRequest('Send the purchases to restore.', 'invalid_field');
  }
  const txns = [];
  for (const jws of signedTransactions) txns.push(await verifyTransaction(jws));
  return applyClientTransactions(user.id, user.email, txns);
});
