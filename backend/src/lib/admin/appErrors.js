import { query, tx } from '../db.js';
import { badRequest, notFound } from '../http.js';
import { audit } from './auth.js';
import { containsPattern, pageOf, pageParams } from './common.js';

// The panel's App errors page: crash reports the app sends to POST /api/client-errors (kept 30 days), grouped by
// message. A group is open while any of its reports is unresolved, so a fixed error that comes back reopens itself.

const KEY = 'md5(e.message)';
const STATUSES = ['open', 'resolved', 'all'];

const groupKey = (value) => {
  const key = String(value ?? '').toLowerCase();
  if (!/^[0-9a-f]{32}$/.test(key)) throw notFound('No such error.');
  return key;
};

const group = (r) => ({
  key: r.key,
  message: r.message,
  reports: r.reports,
  users: r.users,
  platforms: (r.platforms ?? []).filter(Boolean),
  versions: (r.versions ?? []).filter(Boolean),
  open: r.open > 0,
  openReports: r.open,
  firstSeen: r.first_seen.toISOString(),
  lastSeen: r.last_seen.toISOString(),
  resolvedAt: r.open > 0 ? null : (r.resolved_at?.toISOString() ?? null),
  resolvedBy: r.open > 0 ? '' : (r.resolved_by ?? ''),
});

const GROUP_SQL = `${KEY} AS key, min(e.message) AS message, count(*)::int AS reports,
            count(DISTINCT e.user_id)::int AS users,
            array_agg(DISTINCT e.platform) AS platforms,
            (array_agg(DISTINCT e.app_version))[1:8] AS versions,
            count(*) FILTER (WHERE e.resolved_at IS NULL)::int AS open,
            min(e.created_at) AS first_seen, max(e.created_at) AS last_seen,
            max(e.resolved_at) AS resolved_at,
            (array_agg(e.resolved_by ORDER BY e.resolved_at DESC NULLS LAST))[1] AS resolved_by`;

// GET /api/admin/errors?status=open|resolved|all&platform=&q=&page=
export async function listAppErrors(req) {
  const status = STATUSES.includes(req.query.status) ? req.query.status : 'open';
  const params = [];
  const where = [];
  if (typeof req.query.q === 'string' && req.query.q.trim()) {
    params.push(containsPattern(req.query.q));
    where.push(`(e.message ILIKE $${params.length} OR e.context ILIKE $${params.length} OR e.app_version ILIKE $${params.length})`);
  }
  if (typeof req.query.platform === 'string' && req.query.platform.trim()) {
    params.push(req.query.platform.trim().toLowerCase());
    where.push(`lower(e.platform) = $${params.length}`);
  }
  const having = status === 'open' ? 'HAVING count(*) FILTER (WHERE e.resolved_at IS NULL) > 0' : status === 'resolved' ? 'HAVING count(*) FILTER (WHERE e.resolved_at IS NULL) = 0' : '';
  const paging = pageParams(req.query, { def: 20 });
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT ${GROUP_SQL}, count(*) OVER ()::int AS total
       FROM client_errors e
      ${where.length ? `WHERE ${where.join(' AND ')}` : ''}
      GROUP BY ${KEY} ${having}
      ORDER BY (count(*) FILTER (WHERE e.resolved_at IS NULL) > 0) DESC, max(e.created_at) DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  const platforms = await query("SELECT DISTINCT lower(platform) AS p FROM client_errors WHERE platform <> '' ORDER BY 1 LIMIT 20");
  return { ...pageOf(rows.map(group), rows[0]?.total ?? 0, paging), platforms: platforms.rows.map((r) => r.p) };
}

// GET /api/admin/errors/summary — headline numbers and reports per day for the last 14 days.
export async function appErrorsSummary() {
  const [counts, daily] = await Promise.all([
    query(
      `SELECT (SELECT count(*)::int FROM (SELECT 1 FROM client_errors e GROUP BY ${KEY}
                HAVING count(*) FILTER (WHERE e.resolved_at IS NULL) > 0) g) AS "openGroups",
              count(*) FILTER (WHERE created_at >= now() - interval '24 hours')::int AS day,
              count(*) FILTER (WHERE created_at >= now() - interval '7 days')::int AS week,
              count(DISTINCT user_id) FILTER (WHERE created_at >= now() - interval '7 days')::int AS "usersWeek",
              count(*)::int AS total, max(created_at) AS last_at
         FROM client_errors`,
    ),
    query(
      `SELECT to_char(d AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS day,
              (SELECT count(*)::int FROM client_errors e WHERE e.created_at >= d AND e.created_at < d + interval '1 day') AS count
         FROM generate_series(date_trunc('day', now() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC' - interval '13 days',
                              date_trunc('day', now() AT TIME ZONE 'UTC') AT TIME ZONE 'UTC', interval '1 day') d
        ORDER BY d`,
    ),
  ]);
  const c = counts.rows[0];
  return { openGroups: c.openGroups, day: c.day, week: c.week, usersWeek: c.usersWeek, total: c.total, lastAt: c.last_at?.toISOString() ?? null, daily: daily.rows };
}

// GET /api/admin/errors/:key — the group and its latest reports (with stack traces).
export async function getAppError(req) {
  const key = groupKey(req.params.key);
  const [summary, reports] = await Promise.all([
    query(`SELECT ${GROUP_SQL} FROM client_errors e WHERE ${KEY} = $1 GROUP BY ${KEY}`, [key]),
    query(
      `SELECT e.id, e.platform, e.app_version, e.stack, e.context, e.created_at, e.resolved_at, u.id AS user_id, u.email, u.name
         FROM client_errors e LEFT JOIN users u ON u.id = e.user_id
        WHERE ${KEY} = $1 ORDER BY e.created_at DESC LIMIT 25`,
      [key],
    ),
  ]);
  if (!summary.rows[0]) throw notFound('No such error.');
  return {
    item: {
      ...group(summary.rows[0]),
      latest: reports.rows.map((r) => ({
        id: r.id,
        platform: r.platform,
        appVersion: r.app_version,
        stack: r.stack,
        context: r.context,
        resolved: Boolean(r.resolved_at),
        user: r.user_id ? { id: r.user_id, email: r.email, name: r.name } : null,
        at: r.created_at.toISOString(),
      })),
    },
  };
}

// PATCH /api/admin/errors/:key — { status: 'resolved' | 'open' }
export async function updateAppError(req) {
  const key = groupKey(req.params.key);
  const status = String(req.body.status ?? '');
  if (status !== 'resolved' && status !== 'open') throw badRequest('Unknown status.', 'invalid_field');
  return tx(async (db) => {
    const { rows } = await db.query(
      status === 'resolved'
        ? `UPDATE client_errors e SET resolved_at = now(), resolved_by = $2 WHERE ${KEY} = $1 AND e.resolved_at IS NULL RETURNING e.message`
        : `UPDATE client_errors e SET resolved_at = NULL, resolved_by = '' WHERE ${KEY} = $1 AND e.resolved_at IS NOT NULL RETURNING e.message`,
      status === 'resolved' ? [key, req.admin.email] : [key],
    );
    if (!rows.length) {
      const exists = await db.query(`SELECT 1 FROM client_errors e WHERE ${KEY} = $1 LIMIT 1`, [key]);
      if (!exists.rows[0]) throw notFound('No such error.');
      return { ok: true, changed: 0 };
    }
    await audit(req, status === 'resolved' ? 'error.resolve' : 'error.reopen', { type: 'error', id: key, label: rows[0].message.slice(0, 120), details: { reports: rows.length } }, db);
    return { ok: true, changed: rows.length };
  });
}

// DELETE /api/admin/errors/:key — removes every report of this error.
export async function deleteAppError(req) {
  const key = groupKey(req.params.key);
  return tx(async (db) => {
    const { rows } = await db.query(`DELETE FROM client_errors e WHERE ${KEY} = $1 RETURNING e.message`, [key]);
    if (!rows.length) throw notFound('No such error.');
    await audit(req, 'error.delete', { type: 'error', id: key, label: rows[0].message.slice(0, 120), details: { reports: rows.length } }, db);
    return { ok: true, deleted: rows.length };
  });
}
