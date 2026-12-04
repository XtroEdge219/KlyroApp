import { submitAssignment } from '@/lib/classroom.js';
import { json, route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

export const POST = route({ roles: ['student'] }, async ({ userId, params, body }) =>
  json(await submitAssignment(userId, params.ref, body), 201),
);
