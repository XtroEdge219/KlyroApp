import { route } from '@/lib/route.js';
import { exportUsers } from '@/lib/admin/users.js';

export const GET = route({ auth: 'admin' }, exportUsers);
