import { route } from '@/lib/route.js';
import { adminLogout } from '@/lib/admin/session.js';

export const POST = route({ auth: 'admin' }, adminLogout);
