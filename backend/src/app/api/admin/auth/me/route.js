import { route } from '@/lib/route.js';

/** GET /api/admin/auth/me: who the token belongs to. */
export const GET = route({ auth: 'admin' }, ({ admin }) => ({ admin }));
