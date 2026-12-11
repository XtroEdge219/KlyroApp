import { route } from '@/lib/route.js';
import { listAppErrors } from '@/lib/admin/appErrors.js';

export const GET = route({ auth: 'admin' }, listAppErrors);
