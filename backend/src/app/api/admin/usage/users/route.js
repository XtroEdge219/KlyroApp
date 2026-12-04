import { route } from '@/lib/route.js';
import { usageUsers } from '@/lib/admin/usage.js';

export const GET = route({ auth: 'admin' }, usageUsers);
