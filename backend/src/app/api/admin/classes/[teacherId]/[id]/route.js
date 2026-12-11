import { route } from '@/lib/route.js';
import { getClass } from '@/lib/admin/classes.js';

export const GET = route({ auth: 'admin' }, getClass);
