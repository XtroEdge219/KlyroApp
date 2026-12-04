import { route } from '@/lib/route.js';
import { listSubscriptionEvents } from '@/lib/admin/subscriptions.js';

export const GET = route({ auth: 'admin' }, listSubscriptionEvents);
