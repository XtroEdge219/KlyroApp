import { route } from '@/lib/route.js';
import { resetAdminPassword } from '@/lib/admin/admins.js';

export const POST = route({ auth: 'admin' }, resetAdminPassword);
