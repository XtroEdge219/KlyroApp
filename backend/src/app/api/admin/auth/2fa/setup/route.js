import { route } from '@/lib/route.js';
import { twoFactorSetup } from '@/lib/admin/session.js';

export const POST = route({ auth: 'admin' }, twoFactorSetup);
