import { route } from '@/lib/route.js';
import { removeClassMember } from '@/lib/admin/classes.js';

export const DELETE = route({ auth: 'admin' }, removeClassMember);
