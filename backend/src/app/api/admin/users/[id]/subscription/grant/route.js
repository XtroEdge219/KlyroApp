import { route } from '@/lib/route.js';
import { grantSubscription } from '@/lib/admin/subscriptions.js';

export const POST = route({ auth: 'admin' }, grantSubscription);
