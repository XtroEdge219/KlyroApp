import { runAfterResponse } from './background.js';
import { query } from './db.js';

// "Opened the app today" bookkeeping for the admin panel. Called on every authenticated request, so it
// must be cheap: one in-memory check per request, one upsert per user at most every few minutes
// (per server instance, which only means a few extra writes).

const EVERY_MS = 5 * 60_000;
const MAX_TRACKED = 50_000;
const lastWrite = new Map();

export function resetActivityThrottle() {
  lastWrite.clear();
}

/** Fire-and-forget; a failure here never affects the request. */
export function touchActivity(userId, now = Date.now()) {
  const prev = lastWrite.get(userId);
  if (prev && now - prev < EVERY_MS) return;
  if (lastWrite.size >= MAX_TRACKED) lastWrite.clear();
  lastWrite.set(userId, now);
  runAfterResponse(
    query(
      `INSERT INTO user_activity (user_id, day) VALUES ($1, (now() AT TIME ZONE 'utc')::date)
       ON CONFLICT (user_id, day) DO UPDATE SET last_seen_at = now()`,
      [userId],
    ).catch((e) => {
      lastWrite.delete(userId);
      console.error('[activity] write failed:', e.message);
    }),
  );
}
