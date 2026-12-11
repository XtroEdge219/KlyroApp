import { route } from '@/lib/route.js';
import { listLibrary } from '@/lib/admin/library.js';

export const GET = route({ auth: 'admin' }, listLibrary);
