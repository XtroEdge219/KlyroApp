import { route } from '@/lib/route.js';
import { aiCalls } from '@/lib/admin/ai.js';

export const GET = route({ auth: 'admin' }, aiCalls);
