import { Router } from 'express';
import rateLimit, { ipKeyGenerator } from 'express-rate-limit';
import { query } from '../db.js';
import { verifyAccessToken } from '../security.js';

// Crash reports from the app (POST /api/client-errors). Open to signed-out callers because
// the sign-in screens can crash too, so it is tightly rate limited per address and every
// field is clamped. A bearer token, when present and valid, ties the report to a user.
export const clientErrorsRouter = Router();

const limiter = rateLimit({
  windowMs: 60 * 1000,
  limit: 20,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  keyGenerator: (req) => ipKeyGenerator(req.ip),
  message: { error: { message: 'Too many reports.', code: 'rate_limited' } },
});

const RETENTION_DAYS = 30;

const text = (v, max) => (typeof v === 'string' ? v.slice(0, max) : '');

function reporter(req) {
  const [scheme, token] = (req.get('authorization') ?? '').split(' ');
  if (scheme?.toLowerCase() !== 'bearer' || !token) return null;
  try {
    return verifyAccessToken(token).userId;
  } catch {
    return null;
  }
}

clientErrorsRouter.post('/', limiter, async (req, res) => {
  const b = req.body ?? {};
  const message = text(b.message, 1000);
  if (!message) {
    res.status(400).json({ error: { message: 'Send an error message.', code: 'invalid_report' } });
    return;
  }
  await query(
    `INSERT INTO client_errors (user_id, platform, app_version, message, stack, context)
     VALUES ($1, $2, $3, $4, $5, $6)`,
    [
      reporter(req),
      text(b.platform, 40),
      text(b.appVersion, 40),
      message,
      text(b.stack, 8000),
      text(b.context, 200),
    ],
  );
  // Housekeeping rides along on writes instead of needing a scheduler.
  if (Math.random() < 0.02) {
    query(`DELETE FROM client_errors WHERE created_at < now() - make_interval(days => $1)`, [RETENTION_DAYS]).catch(
      () => {},
    );
  }
  res.status(201).json({ ok: true });
});
