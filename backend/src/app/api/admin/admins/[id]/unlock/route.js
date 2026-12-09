import { route } from '@/lib/route.js';
import { unlockAdmin } from '@/lib/admin/admins.js';

export const POST = route({ auth: 'admin' }, unlockAdmin);
