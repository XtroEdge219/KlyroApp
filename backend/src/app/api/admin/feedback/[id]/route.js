import { route } from '@/lib/route.js';
import { updateFeedback } from '@/lib/admin/feedback.js';

export const PATCH = route({ auth: 'admin' }, updateFeedback);
