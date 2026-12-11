import { route } from '@/lib/route.js';
import { newJoinCode } from '@/lib/admin/classes.js';

export const POST = route({ auth: 'admin' }, newJoinCode);
