import { route } from '@/lib/route.js';
import { adminLoginVerify, LOGIN_LIMIT } from '@/lib/admin/session.js';

/** POST /api/admin/auth/login/verify: second sign-in step (authenticator or recovery code). */
export const POST = route({ auth: false, limits: [LOGIN_LIMIT] }, adminLoginVerify);
