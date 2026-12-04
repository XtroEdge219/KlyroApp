import { route } from '@/lib/route.js';
import { resetTrial } from '@/lib/admin/subscriptions.js';

export const POST = route({ auth: 'admin' }, resetTrial);
