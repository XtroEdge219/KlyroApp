import { findVisibleAvatar } from '@/lib/avatars.js';
import { notFound } from '@/lib/http.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

// GET /api/avatars/:userId — own picture, or that of someone you share a class with.
export const GET = route({}, async ({ userId, params }) => {
  if (!/^[0-9a-f-]{36}$/i.test(params.userId)) throw notFound();
  const a = await findVisibleAvatar(params.userId, userId);
  if (!a) throw notFound('No picture.');
  return new Response(a.data, {
    headers: {
      'Content-Type': a.content_type,
      'Cache-Control': 'private, no-cache',
      'X-Content-Type-Options': 'nosniff',
    },
  });
});
