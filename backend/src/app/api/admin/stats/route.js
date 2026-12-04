import { route } from '@/lib/route.js';
import { dashboardStats } from '@/lib/admin/stats.js';

export const GET = route({ auth: 'admin' }, dashboardStats);
