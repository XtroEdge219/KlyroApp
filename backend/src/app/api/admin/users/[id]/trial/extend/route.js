import { route } from '@/lib/route.js';
import { extendTrial } from '@/lib/admin/subscriptions.js';

export const POST = route({ auth: 'admin' }, extendTrial);
