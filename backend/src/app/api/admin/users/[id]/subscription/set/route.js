import { route } from '@/lib/route.js';
import { setSubscription } from '@/lib/admin/subscriptions.js';

export const POST = route({ auth: 'admin' }, setSubscription);
