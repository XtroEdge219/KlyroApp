import { query } from './db.js';
import { HttpError } from './http.js';

// Fixed-window counters kept in Postgres. Serverless instances don't share memory, so an in-process
// limiter would reset on every cold start and never add up across instances; a row per (key, window)
// does both. One small upsert per limited request.

/**
 * Counts one hit for [key] in the current window and returns how many hits the window has now.
 * @param {string} key e.g. `auth:203.0.113.7`
 * @param {number} windowSeconds
 */
export async function hit(key, windowSeconds) {
  const { rows } = await query(
    `INSERT INTO rate_limits (key, window_start, hits)
     VALUES ($1, to_timestamp(floor(extract(epoch FROM now()) / $2) * $2), 1)
     ON CONFLICT (key, window_start) DO UPDATE SET hits = rate_limits.hits + 1
     RETURNING hits`,
    [key, windowSeconds],
  );
  // Housekeeping rides along on writes instead of needing a scheduler.
  if (Math.random() < 0.01) {
    query(`DELETE FROM rate_limits WHERE window_start < now() - interval '1 day'`).catch(() => {});
  }
  return rows[0].hits;
}

/**
 * Throws 429 once [key] has been hit more than [limit] times in the window.
 * @param {{key: string, limit: number, windowSeconds: number, message?: string, code?: string}} spec
 */
export async function enforceLimit({ key, limit, windowSeconds, message = 'Too many requests. Try again shortly.', code = 'rate_limited' }) {
  const hits = await hit(key, windowSeconds);
  if (hits > limit) throw new HttpError(429, message, code);
}

/** Clears counters whose key starts with [prefix] (tests). */
export const resetLimits = (prefix = '') => query('DELETE FROM rate_limits WHERE key LIKE $1', [`${prefix}%`]);
