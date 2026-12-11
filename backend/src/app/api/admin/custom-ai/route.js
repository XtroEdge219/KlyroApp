import { route } from '@/lib/route.js';
import { getCustomAiAccess } from '@/lib/admin/customAi.js';

export const GET = route({ auth: 'admin' }, getCustomAiAccess);
