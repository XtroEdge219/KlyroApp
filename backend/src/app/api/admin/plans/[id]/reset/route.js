import { route } from '@/lib/route.js';
import { resetPlan } from '@/lib/admin/plans.js';

export const POST = route({ auth: 'admin' }, resetPlan);
