import { route } from '@/lib/route.js';
import { unsuspendUser } from '@/lib/admin/users.js';

export const POST = route({ auth: 'admin' }, unsuspendUser);
