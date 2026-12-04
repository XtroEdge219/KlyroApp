import { route } from '@/lib/route.js';
import { resetAiQuota } from '@/lib/admin/ai.js';

export const POST = route({ auth: 'admin' }, resetAiQuota);
