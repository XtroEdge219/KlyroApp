import { route } from '@/lib/route.js';
import { disableCustomModel } from '@/lib/admin/customAi.js';

export const POST = route({ auth: 'admin' }, disableCustomModel);
