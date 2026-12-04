import { listMembers } from '@/lib/classroom.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

export const GET = route({ roles: ['teacher'] }, async ({ userId, params }) => ({
  items: await listMembers(userId, params.id),
}));
