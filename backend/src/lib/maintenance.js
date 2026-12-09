import { query } from './db.js';
import { badRequest } from './http.js';

// Background housekeeping. There is no always-on worker on serverless, so the jobs run:
//   - after ordinary requests (route.js calls maybeRunMaintenance(); at most once a minute per instance),
//   - from Vercel Cron (GET /api/cron/maintenance, daily, guarded by CRON_SECRET),
//   - from the admin panel ("Run now").
// Each job claims its row in maintenance_runs with a conditional UPDATE, so two instances never run it at once
// and a job never runs more often than its interval.

export const JOBS = {
  // Scheduled announcements whose time has come.
  announcements: { everySeconds: 60 },
  // ai_usage_events older than the retention period.
  retention: { everySeconds: 24 * 3600 },
};

// ───────── Settings (app_settings key `retention`) ─────────

export const RETENTION_MIN_DAYS = 35; // the monthly AI quota counts this month's rows: never delete those
export const RETENTION_MAX_DAYS = 3650;
// 180 keeps the panel's longest view (90 days compared with the 90 before) complete.
const envDays = () => {
  const n = Number(process.env.AI_USAGE_RETENTION_DAYS);
  return Number.isInteger(n) && (n === 0 || (n >= RETENTION_MIN_DAYS && n <= RETENTION_MAX_DAYS)) ? n : 180;
};

/** { aiUsageDays (0 = keep forever), source: 'default'|'panel', updatedAt, updatedBy } */
export async function getRetention() {
  const { rows } = await query("SELECT value, updated_at, updated_by FROM app_settings WHERE key = 'retention'");
  const saved = rows[0]?.value?.aiUsageDays;
  const panel = Number.isInteger(saved);
  return {
    aiUsageDays: panel ? saved : envDays(),
    source: panel ? 'panel' : 'default',
    defaultDays: envDays(),
    updatedAt: rows[0]?.updated_at?.toISOString() ?? null,
    updatedBy: rows[0]?.updated_by ?? '',
  };
}

export function cleanRetentionDays(value) {
  const n = typeof value === 'string' && value.trim() !== '' ? Number(value) : value;
  if (n === 0) return 0;
  if (!Number.isInteger(n) || n < RETENTION_MIN_DAYS || n > RETENTION_MAX_DAYS) {
    throw badRequest(`Keep AI usage for ${RETENTION_MIN_DAYS}–${RETENTION_MAX_DAYS} days, or 0 to keep it forever.`, 'invalid_field');
  }
  return n;
}

export async function saveRetention(days, adminEmail) {
  await query(
    `INSERT INTO app_settings (key, value, updated_at, updated_by) VALUES ('retention', $1, now(), $2)
     ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now(), updated_by = EXCLUDED.updated_by`,
    [JSON.stringify({ aiUsageDays: cleanRetentionDays(days) }), adminEmail],
  );
  return getRetention();
}

// ───────── Jobs ─────────

const BATCH = 5000;
const MAX_BATCHES = 40; // 200k rows per run; the next run continues

/** Deletes ai_usage_events older than the retention period, in batches so no single statement runs long. */
export async function purgeOldAiUsage({ days } = {}) {
  const keep = days ?? (await getRetention()).aiUsageDays;
  if (!keep) return { deleted: 0, keptDays: 0 };
  let deleted = 0;
  for (let i = 0; i < MAX_BATCHES; i++) {
    const { rowCount } = await query(
      `DELETE FROM ai_usage_events WHERE id IN (
         SELECT id FROM ai_usage_events WHERE created_at < now() - make_interval(days => $1) LIMIT $2)`,
      [keep, BATCH],
    );
    deleted += rowCount;
    if (rowCount < BATCH) break;
  }
  return { deleted, keptDays: keep };
}

async function sendDue() {
  // Imported lazily: announcements.js pulls in the admin helpers, which ordinary app requests don't need.
  const { sendDueAnnouncements } = await import('./admin/announcements.js');
  return sendDueAnnouncements();
}

const RUNNERS = { announcements: sendDue, retention: () => purgeOldAiUsage() };

/** Claims [job] when its interval has passed (or always with force). True when this caller should run it. */
async function claim(job, force) {
  await query('INSERT INTO maintenance_runs (job) VALUES ($1) ON CONFLICT DO NOTHING', [job]);
  const { rowCount } = await query(
    `UPDATE maintenance_runs SET last_run_at = now()
      WHERE job = $1 AND ($3 OR last_run_at < now() - make_interval(secs => $2))`,
    [job, JOBS[job].everySeconds, force],
  );
  return rowCount === 1;
}

/**
 * Runs the jobs that are due. Returns { job: result } for the ones that ran. A failing job is recorded and
 * does not stop the others.
 */
export async function runMaintenance({ force = false, jobs = Object.keys(JOBS) } = {}) {
  const out = {};
  for (const job of jobs) {
    if (!(await claim(job, force))) continue;
    let result;
    try {
      result = { ok: true, ...(await RUNNERS[job]()) };
    } catch (e) {
      result = { ok: false, error: String(e?.message ?? e).slice(0, 200) };
    }
    await query('UPDATE maintenance_runs SET last_result = $2 WHERE job = $1', [job, JSON.stringify(result)]);
    out[job] = result;
  }
  return out;
}

let lastLocalCheck = 0;

/**
 * Cheap enough to call after every request: at most one database check a minute per server instance.
 * Off when MAINTENANCE_AUTO=false (tests set it, so background jobs never race a test).
 */
export function maybeRunMaintenance() {
  if (process.env.MAINTENANCE_AUTO === 'false') return null;
  const now = Date.now();
  if (now - lastLocalCheck < 60_000) return null;
  lastLocalCheck = now;
  return runMaintenance().catch(() => null);
}

/** Last run of every job, for the panel. */
export async function maintenanceStatus() {
  const { rows } = await query('SELECT job, last_run_at, last_result FROM maintenance_runs');
  const byJob = Object.fromEntries(rows.map((r) => [r.job, r]));
  return Object.fromEntries(
    Object.keys(JOBS).map((job) => {
      const r = byJob[job];
      const ran = r && r.last_run_at.getTime() > 0;
      return [job, { lastRunAt: ran ? r.last_run_at.toISOString() : null, lastResult: ran ? r.last_result : null, everySeconds: JOBS[job].everySeconds }];
    }),
  );
}
