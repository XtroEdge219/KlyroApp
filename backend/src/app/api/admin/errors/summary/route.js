import { route } from '@/lib/route.js';
import { appErrorsSummary } from '@/lib/admin/appErrors.js';

export const GET = route({ auth: 'admin' }, appErrorsSummary);
