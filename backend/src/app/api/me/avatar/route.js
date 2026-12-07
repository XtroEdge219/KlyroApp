import { AVATAR_MAX_BYTES, avatarResponse, findVisibleAvatar, removeAvatar, saveAvatar } from '@/lib/avatars.js';
import { notFound } from '@/lib/http.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

// GET /api/me/avatar — the signed-in user's own picture (404 when they have none).
export const GET = route({}, async ({ req, userId }) => {
  const a = await findVisibleAvatar(userId, userId);
  if (!a) throw notFound('No picture.');
  return avatarResponse(req, a);
});

// PUT /api/me/avatar — body is the raw image (PNG / JPEG / WebP, 1 MB max).
export const PUT = route({ body: 'raw', maxBody: AVATAR_MAX_BYTES }, async ({ userId, raw }) => {
  const at = await saveAvatar(userId, raw);
  return { avatarUpdatedAt: at.toISOString() };
});

// DELETE /api/me/avatar
export const DELETE = route({ body: 'none' }, async ({ userId }) => {
  await removeAvatar(userId);
  return { ok: true };
});
