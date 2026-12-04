import { notFound } from '@/lib/http.js';
import { route } from '@/lib/route.js';
import { revokeSession } from '@/lib/security.js';

export const dynamic = 'force-dynamic';

// DELETE /api/me/sessions/:id — sign one device out (own sessions only).
export const DELETE = route({ body: 'none' }, async ({ userId, params }) => {
  if (!/^[0-9a-f-]{36}$/i.test(params.id)) throw notFound();
  const { rowCount } = await revokeSession(userId, params.id);
  if (!rowCount) throw notFound();
  return { ok: true };
});
