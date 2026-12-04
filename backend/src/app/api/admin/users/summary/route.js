import { route } from '@/lib/route.js';
import { usersSummary } from '@/lib/admin/users.js';

export const GET = route({ auth: 'admin' }, usersSummary);
