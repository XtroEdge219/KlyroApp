import { route } from '@/lib/route.js';
import { deleteTestAccounts } from '@/lib/admin/maintenance.js';

export const POST = route({ auth: 'admin' }, deleteTestAccounts);
