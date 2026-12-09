import { route } from '@/lib/route.js';
import { resetAdminTwoFactor } from '@/lib/admin/admins.js';

export const POST = route({ auth: 'admin' }, resetAdminTwoFactor);
