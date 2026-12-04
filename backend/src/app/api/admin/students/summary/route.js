import { route } from '@/lib/route.js';
import { studentsSummary } from '@/lib/admin/people.js';

export const GET = route({ auth: 'admin' }, studentsSummary);
