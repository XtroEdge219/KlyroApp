import { route } from '@/lib/route.js';
import { listFeedback } from '@/lib/admin/feedback.js';

export const GET = route({ auth: 'admin' }, listFeedback);
