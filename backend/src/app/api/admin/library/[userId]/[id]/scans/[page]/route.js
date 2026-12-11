import { route } from '@/lib/route.js';
import { getLibraryScan } from '@/lib/admin/library.js';

export const GET = route({ auth: 'admin' }, getLibraryScan);
