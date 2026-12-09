import { route } from '@/lib/route.js';
import { maintenanceView, updateMaintenance } from '@/lib/admin/maintenance.js';

export const GET = route({ auth: 'admin' }, maintenanceView);
export const PUT = route({ auth: 'admin' }, updateMaintenance);
