import { route } from '@/lib/route.js';
import { aiHealth } from '@/lib/admin/settings.js';

export const GET = route({ auth: 'admin' }, aiHealth);
