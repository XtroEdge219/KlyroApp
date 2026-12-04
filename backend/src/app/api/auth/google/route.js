import { authLimit, socialSignIn } from '@/lib/authFlow.js';
import { verifyGoogleIdToken } from '@/lib/google.js';
import { json, route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

// POST /api/auth/google — signs in with a Google ID token obtained by the app.
export const POST = route({ auth: false, limits: [authLimit] }, async (ctx) => {
  const identity = await verifyGoogleIdToken(ctx.body.idToken);
  const { status, data } = await socialSignIn(ctx, 'google', identity);
  return json(data, status);
});
