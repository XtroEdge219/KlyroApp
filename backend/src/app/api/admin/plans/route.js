import { json, route } from '@/lib/route.js';
import { listPlans, createPlan } from '@/lib/admin/plans.js';

export const GET = route({ auth: 'admin' }, listPlans);
export const POST = route({ auth: 'admin' }, async (ctx) => json(await createPlan(ctx), 201));
