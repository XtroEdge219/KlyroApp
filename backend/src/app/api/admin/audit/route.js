import { route } from '@/lib/route.js';
import { listAudit } from '@/lib/admin/audit.js';

export const GET = route({ auth: 'admin' }, listAudit);
