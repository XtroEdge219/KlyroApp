import { regenerateJoinCode } from '@/lib/classroom.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

export const POST = route({ roles: ['teacher'] }, async ({ userId, params }) => ({
  joinCode: await regenerateJoinCode(userId, params.id),
}));
