import { route } from '@/lib/route.js';
import { unlockUser } from '@/lib/admin/users.js';

export const POST = route({ auth: 'admin' }, unlockUser);
