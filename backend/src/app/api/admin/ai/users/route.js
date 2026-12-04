import { route } from '@/lib/route.js';
import { aiUsers } from '@/lib/admin/ai.js';

export const GET = route({ auth: 'admin' }, aiUsers);
