import { route } from '@/lib/route.js';
import { adminChangePassword } from '@/lib/admin/session.js';

export const POST = route({ auth: 'admin' }, adminChangePassword);
