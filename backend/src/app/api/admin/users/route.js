import { route } from '@/lib/route.js';
import { listUsers } from '@/lib/admin/users.js';

export const GET = route({ auth: 'admin' }, listUsers);
