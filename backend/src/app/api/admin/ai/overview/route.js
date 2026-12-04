import { route } from '@/lib/route.js';
import { aiOverview } from '@/lib/admin/ai.js';

export const GET = route({ auth: 'admin' }, aiOverview);
