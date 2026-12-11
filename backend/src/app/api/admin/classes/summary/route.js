import { route } from '@/lib/route.js';
import { classesSummary } from '@/lib/admin/classes.js';

export const GET = route({ auth: 'admin' }, classesSummary);
