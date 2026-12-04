import { assignmentPaper } from '@/lib/classroom.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

export const GET = route({ roles: ['student'] }, ({ userId, params }) => assignmentPaper(userId, params.ref));
