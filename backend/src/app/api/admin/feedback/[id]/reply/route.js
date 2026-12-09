import { route } from '@/lib/route.js';
import { replyFeedback } from '@/lib/admin/feedback.js';

export const POST = route({ auth: 'admin' }, replyFeedback);
