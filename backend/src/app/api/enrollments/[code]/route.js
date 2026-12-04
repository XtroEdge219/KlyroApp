import { leaveClass } from '@/lib/classroom.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

export const DELETE = route({ roles: ['student'] }, async ({ userId, params }) => {
  await leaveClass(userId, params.code);
  return { ok: true };
});
