import { route } from '@/lib/route.js';
import { securitySettings, updateSecuritySettings } from '@/lib/admin/admins.js';

export const GET = route({ auth: 'admin' }, securitySettings);
export const PUT = route({ auth: 'admin' }, updateSecuritySettings);
