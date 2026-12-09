import { route } from '@/lib/route.js';
import { runMaintenanceNow } from '@/lib/admin/maintenance.js';

export const POST = route({ auth: 'admin' }, runMaintenanceNow);
