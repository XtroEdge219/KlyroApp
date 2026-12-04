import { route } from '@/lib/route.js';
import { listSubscriptions } from '@/lib/admin/subscriptions.js';

export const GET = route({ auth: 'admin' }, listSubscriptions);
