import { route } from '@/lib/route.js';
import { setAiBlocked } from '@/lib/admin/ai.js';

export const POST = route({ auth: 'admin' }, setAiBlocked);
