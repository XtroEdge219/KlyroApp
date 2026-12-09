import { route } from '@/lib/route.js';
import { twoFactorStatus } from '@/lib/admin/session.js';

export const GET = route({ auth: 'admin' }, twoFactorStatus);
