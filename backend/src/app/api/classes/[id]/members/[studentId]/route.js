import { removeMember } from '@/lib/classroom.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

export const DELETE = route({ roles: ['teacher'] }, async ({ userId, params }) => {
  await removeMember(userId, params.id, params.studentId);
  return { ok: true };
});
