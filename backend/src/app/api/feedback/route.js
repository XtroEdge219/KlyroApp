import { json, route } from '@/lib/route.js';
import { FEEDBACK_LIMIT, sendFeedback } from '@/lib/feedback.js';

/** POST /api/feedback: a message from the app to the admins' Feedback inbox. */
export const POST = route({ auth: 'user', limits: [FEEDBACK_LIMIT], maxBody: 64 * 1024 }, async (ctx) => json(await sendFeedback(ctx), 201));
