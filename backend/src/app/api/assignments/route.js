import { listAssignments } from '@/lib/classroom.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

export const GET = route({ roles: ['student'] }, async ({ userId }) => ({ items: await listAssignments(userId) }));
