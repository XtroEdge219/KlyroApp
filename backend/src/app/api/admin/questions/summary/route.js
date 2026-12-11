import { route } from '@/lib/route.js';
import { questionsSummary } from '@/lib/admin/questions.js';

export const GET = route({ auth: 'admin' }, questionsSummary);
