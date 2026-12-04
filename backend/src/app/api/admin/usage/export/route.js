import { route } from '@/lib/route.js';
import { exportUsage } from '@/lib/admin/usage.js';

export const GET = route({ auth: 'admin' }, exportUsage);
