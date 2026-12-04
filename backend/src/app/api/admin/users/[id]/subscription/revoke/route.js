import { route } from '@/lib/route.js';
import { revokeSubscription } from '@/lib/admin/subscriptions.js';

export const POST = route({ auth: 'admin' }, revokeSubscription);
