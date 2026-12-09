import { route } from '@/lib/route.js';
import { twoFactorNewRecoveryCodes, LOGIN_LIMIT } from '@/lib/admin/session.js';

export const POST = route({ auth: 'admin', limits: [LOGIN_LIMIT] }, twoFactorNewRecoveryCodes);
