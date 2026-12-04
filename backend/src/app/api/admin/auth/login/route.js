import { route } from '@/lib/route.js';
import { adminLogin, LOGIN_LIMIT } from '@/lib/admin/session.js';

export const POST = route({ auth: false, limits: [LOGIN_LIMIT] }, adminLogin);
