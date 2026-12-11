import { route } from '@/lib/route.js';
import { deleteCustomModel } from '@/lib/admin/customAi.js';

export const DELETE = route({ auth: 'admin' }, deleteCustomModel);
