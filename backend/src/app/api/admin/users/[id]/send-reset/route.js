import { route } from '@/lib/route.js';
import { sendReset } from '@/lib/admin/users.js';

export const POST = route({ auth: 'admin' }, sendReset);
