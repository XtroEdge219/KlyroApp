import { route } from '@/lib/route.js';
import { exportAudit } from '@/lib/admin/audit.js';

export const GET = route({ auth: 'admin' }, exportAudit);
