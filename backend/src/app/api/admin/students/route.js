import { route } from '@/lib/route.js';
import { listStudents } from '@/lib/admin/people.js';

export const GET = route({ auth: 'admin' }, listStudents);
