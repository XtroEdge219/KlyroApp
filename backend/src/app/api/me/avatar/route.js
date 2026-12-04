import { AVATAR_MAX_BYTES, removeAvatar, saveAvatar } from '@/lib/avatars.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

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
