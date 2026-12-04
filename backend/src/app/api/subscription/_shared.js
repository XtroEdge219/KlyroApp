import { unauthorized } from '@/lib/http.js';
import { findById } from '@/lib/users.js';

// One counter per signed-in person shared by every subscription write (as the Express limiter was):
// 120 requests per 15 minutes.
export const subscriptionLimit = [
  {
    key: ({ userId }) => `subscription:${userId}`,
    limit: 120,
    windowSeconds: 15 * 60,
    message: 'Too many requests. Try again shortly.',
  },
];

/** The signed-in account's full row (email, name); 401 if it was deleted meanwhile. */
export async function account({ userId }) {
  const user = await findById(userId);
  if (!user) throw unauthorized('Your account no longer exists.');
  return user;
}

/** `scheme://host` the request came in on (Express: req.protocol + Host, trusting the proxy). */
export function origin(req) {
  const host = req.headers.get('x-forwarded-host') || req.headers.get('host') || new URL(req.url).host;
  const proto = (req.headers.get('x-forwarded-proto') || new URL(req.url).protocol.replace(':', '')).split(',')[0].trim();
  return `${proto}://${host}`;
}
