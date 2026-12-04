import { route } from '@/lib/route.js';
import { exportSubscriptions } from '@/lib/admin/subscriptions.js';

export const GET = route({ auth: 'admin' }, exportSubscriptions);
