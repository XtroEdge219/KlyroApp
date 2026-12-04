import { route } from '@/lib/route.js';
import { getPlan, updatePlan, deletePlan } from '@/lib/admin/plans.js';

export const GET = route({ auth: 'admin' }, getPlan);
export const PUT = route({ auth: 'admin' }, updatePlan);
export const DELETE = route({ auth: 'admin' }, deletePlan);
