import { route } from '@/lib/route.js';
import { subscriptionsSummary } from '@/lib/admin/subscriptions.js';

export const GET = route({ auth: 'admin' }, subscriptionsSummary);
