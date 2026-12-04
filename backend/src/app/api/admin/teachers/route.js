import { route } from '@/lib/route.js';
import { listTeachers } from '@/lib/admin/people.js';

export const GET = route({ auth: 'admin' }, listTeachers);
