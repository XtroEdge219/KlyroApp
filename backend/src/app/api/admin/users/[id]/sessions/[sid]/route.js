import { route } from '@/lib/route.js';
import { revokeUserSession } from '@/lib/admin/users.js';

export const DELETE = route({ auth: 'admin' }, revokeUserSession);
