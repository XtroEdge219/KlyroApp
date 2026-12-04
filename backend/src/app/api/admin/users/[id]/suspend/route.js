import { route } from '@/lib/route.js';
import { suspendUser } from '@/lib/admin/users.js';

export const POST = route({ auth: 'admin' }, suspendUser);
