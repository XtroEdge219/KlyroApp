import { route } from '@/lib/route.js';
import { revenueReport } from '@/lib/admin/revenue.js';

export const GET = route({ auth: 'admin' }, revenueReport);
