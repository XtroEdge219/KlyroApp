import { route } from '@/lib/route.js';
import { getUser, deleteUser } from '@/lib/admin/users.js';

export const GET = route({ auth: 'admin' }, getUser);
export const DELETE = route({ auth: 'admin' }, deleteUser);
