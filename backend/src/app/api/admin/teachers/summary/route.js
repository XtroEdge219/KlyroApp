import { route } from '@/lib/route.js';
import { teachersSummary } from '@/lib/admin/people.js';

export const GET = route({ auth: 'admin' }, teachersSummary);
