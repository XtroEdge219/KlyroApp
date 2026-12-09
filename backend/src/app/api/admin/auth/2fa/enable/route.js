import { route } from '@/lib/route.js';
import { twoFactorEnable, LOGIN_LIMIT } from '@/lib/admin/session.js';

export const POST = route({ auth: 'admin', limits: [LOGIN_LIMIT] }, twoFactorEnable);
