import { query } from './db.js';
import { badRequest } from './http.js';

// Feedback and support messages sent from the app (Profile › Send feedback). Admins read and answer them in the
// panel's Feedback page (src/lib/admin/feedback.js); a reply arrives in the app as a notification.

export const CATEGORIES = ['bug', 'idea', 'question', 'other'];
export const MESSAGE_MIN = 5;
export const MESSAGE_MAX = 2000;

/** For route({ limits }): ten messages a day per account is plenty for real use and stops floods. */
export const FEEDBACK_LIMIT = {
  key: (ctx) => `feedback:${ctx.userId}`,
  limit: 10,
  windowSeconds: 24 * 3600,
  message: 'You have sent a lot of feedback today. Thank you! Please try again tomorrow.',
};

const short = (value, max) => (typeof value === 'string' ? value.trim().slice(0, max) : '');

// POST /api/feedback — { category, message, appVersion?, platform? } → 201 { id, ok }
export async function sendFeedback(ctx) {
  const category = String(ctx.body.category ?? '');
  if (!CATEGORIES.includes(category)) throw badRequest('Choose what your message is about.', 'invalid_field');
  const message = typeof ctx.body.message === 'string' ? ctx.body.message.trim() : '';
  if (message.length < MESSAGE_MIN) throw badRequest('Write a little more so we can help.', 'invalid_field');
  if (message.length > MESSAGE_MAX) throw badRequest(`Keep it under ${MESSAGE_MAX} characters.`, 'invalid_field');
  // name/email/role are copied so the message still reads well if the account is deleted later.
  const { rows } = await query(
    `INSERT INTO feedback (user_id, email, name, role, category, message, app_version, platform)
     SELECT u.id, u.email, u.name, u.role, $2, $3, $4, $5 FROM users u WHERE u.id = $1
     RETURNING id`,
    [ctx.userId, category, message, short(ctx.body.appVersion, 40), short(ctx.body.platform, 40)],
  );
  return { id: rows[0].id, ok: true };
}
