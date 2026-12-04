import { verifyAppleIdentityToken } from '@/lib/appleSignIn.js';
import { authLimit, socialSignIn } from '@/lib/authFlow.js';
import { json, route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/apple — { identityToken, nonce, name?, role? } from Sign in with Apple.
// Apple shares the person's name only on the very first sign-in, so the app passes it along.
export const POST = route({ auth: false, limits: [authLimit] }, async (ctx) => {
  const identity = await verifyAppleIdentityToken({
    identityToken: ctx.body.identityToken,
    nonce: ctx.body.nonce,
    name: ctx.body.name,
  });
  const { status, data } = await socialSignIn(ctx, 'apple', identity);
  return json(data, status);
});
