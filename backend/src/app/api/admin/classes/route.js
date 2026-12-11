import { route } from '@/lib/route.js';
import { listClasses } from '@/lib/admin/classes.js';

export const GET = route({ auth: 'admin' }, listClasses);
