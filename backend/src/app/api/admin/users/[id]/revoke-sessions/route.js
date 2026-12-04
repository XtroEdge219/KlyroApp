import { route } from '@/lib/route.js';
import { revokeUserSessions } from '@/lib/admin/users.js';

export const POST = route({ auth: 'admin' }, revokeUserSessions);
