import { route } from '@/lib/route.js';
import { exportUserData } from '@/lib/admin/users.js';

export const GET = route({ auth: 'admin' }, exportUserData);
