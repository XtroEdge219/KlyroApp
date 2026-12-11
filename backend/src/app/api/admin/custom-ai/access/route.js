import { route } from '@/lib/route.js';
import { grantCustomAi, revokeCustomAi } from '@/lib/admin/customAi.js';

export const POST = route({ auth: 'admin' }, grantCustomAi);
export const DELETE = route({ auth: 'admin' }, revokeCustomAi);
