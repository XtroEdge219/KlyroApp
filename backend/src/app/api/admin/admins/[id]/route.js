import { route } from '@/lib/route.js';
import { deleteAdmin, updateAdmin } from '@/lib/admin/admins.js';

export const PATCH = route({ auth: 'admin' }, updateAdmin);
export const DELETE = route({ auth: 'admin' }, deleteAdmin);
