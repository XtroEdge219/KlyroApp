import { route } from '@/lib/route.js';
import { usageOverview } from '@/lib/admin/usage.js';

export const GET = route({ auth: 'admin' }, usageOverview);
