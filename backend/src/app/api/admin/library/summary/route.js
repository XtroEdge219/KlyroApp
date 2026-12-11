import { route } from '@/lib/route.js';
import { librarySummary } from '@/lib/admin/library.js';

export const GET = route({ auth: 'admin' }, librarySummary);
