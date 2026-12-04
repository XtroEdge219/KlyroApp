import { query } from '@/lib/db.js';
import { failure, json, route } from '@/lib/route.js';
import { bearerToken, verifyAccessToken } from '@/lib/security.js';

export const dynamic = 'force-dynamic';

// Crash reports from the app. Open to signed-out callers because the sign-in screens can crash
// too, so it is tightly rate limited per address and every field is clamped. A bearer token,
// when present and valid, ties the report to a user.
const RETENTION_DAYS = 30;

const text = (v, max) => (typeof v === 'string' ? v.slice(0, max) : '');

function reporter(req) {
  const token = bearerToken(req);
  if (!token) return null;
  try {
    return verifyAccessToken(token).userId;
  } catch {
    return null;
  }
}

export const POST = route(
  {
    auth: false,
    limits: [{ key: (ctx) => `client-errors:${ctx.ip}`, limit: 20, windowSeconds: 60, message: 'Too many reports.' }],
  },
  async ({ req, body }) => {
    const message = text(body.message, 1000);
    if (!message) return failure(400, 'Send an error message.', 'invalid_report');
    await query(
      `INSERT INTO client_errors (user_id, platform, app_version, message, stack, context)
       VALUES ($1, $2, $3, $4, $5, $6)`,
      [
        reporter(req),
        text(body.platform, 40),
        text(body.appVersion, 40),
        message,
        text(body.stack, 8000),
        text(body.context, 200),
      ],
    );
    // Housekeeping rides along on writes instead of needing a scheduler.
    if (Math.random() < 0.02) {
      query('DELETE FROM client_errors WHERE created_at < now() - make_interval(days => $1)', [RETENTION_DAYS]).catch(
        () => {},
      );
    }
    return json({ ok: true }, 201);
  },
);
