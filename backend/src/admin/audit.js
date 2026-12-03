import { Router } from 'express';
import { query } from '../db.js';
import { audit } from './auth.js';
import { containsPattern, csvCell, pageOf, pageParams, sendCsv } from './common.js';

export const auditRouter = Router();

const EXPORT_LIMIT = 5000;
const RANGE_HOURS = { '24h': 24, '7d': 7 * 24, '30d': 30 * 24, '90d': 90 * 24 };

// WHERE + params for the list and the export: ?range=24h|7d|30d|90d (none = all time) &action=&q=
function auditFilter(q) {
  const where = [];
  const params = [];
  if (typeof q.action === 'string' && q.action) {
    // `user` matches every `user.*` action
    params.push(`${q.action.replace(/[\\%_]/g, '\\$&')}%`);
    where.push(`action LIKE $${params.length}`);
  }
  if (typeof q.q === 'string' && q.q.trim()) {
    params.push(containsPattern(q.q));
    where.push(`(admin_email ILIKE $${params.length} OR target_label ILIKE $${params.length} OR action ILIKE $${params.length})`);
  }
  if (Object.hasOwn(RANGE_HOURS, q.range)) {
    params.push(RANGE_HOURS[q.range]);
    where.push(`created_at >= now() - make_interval(hours => $${params.length}::int)`);
  }
  return { where: where.length ? `WHERE ${where.join(' AND ')}` : '', params };
}

// GET /api/admin/audit?q=&action=&range=&page= — newest first. `q` matches the admin, the target or the action.
auditRouter.get('/audit', async (req, res) => {
  const { where, params } = auditFilter(req.query);
  const paging = pageParams(req.query);
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT id, admin_email, action, target_type, target_id, target_label, details, ip, created_at,
            count(*) OVER ()::int AS total
       FROM admin_audit_log
      ${where}
      ORDER BY created_at DESC, id DESC
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  res.json(
    pageOf(
      rows.map((r) => ({
        id: r.id,
        admin: r.admin_email,
        action: r.action,
        targetType: r.target_type,
        targetId: r.target_id,
        targetLabel: r.target_label,
        details: r.details,
        ip: r.ip,
        at: r.created_at.toISOString(),
      })),
      rows[0]?.total ?? 0,
      paging,
    ),
  );
});

// GET /api/admin/audit/export?<same filters as the list> — CSV download of up to 5,000 newest entries. The export is itself logged.
auditRouter.get('/audit/export', async (req, res) => {
  const { where, params } = auditFilter(req.query);
  const { rows } = await query(
    `SELECT admin_email, action, target_type, target_id, target_label, details, ip, created_at
       FROM admin_audit_log ${where} ORDER BY created_at DESC, id DESC LIMIT ${EXPORT_LIMIT}`,
    params,
  );
  const lines = [['when_utc', 'admin', 'action', 'target_type', 'target_id', 'target', 'ip', 'details'].join(',')];
  for (const r of rows) {
    lines.push(
      [r.created_at.toISOString(), r.admin_email, r.action, r.target_type, r.target_id, r.target_label, r.ip, r.details ? JSON.stringify(r.details) : '']
        .map(csvCell)
        .join(','),
    );
  }
  await audit(req, 'audit.export', {
    type: 'audit',
    label: `${rows.length} log entries`,
    details: { count: rows.length, range: Object.hasOwn(RANGE_HOURS, req.query.range) ? req.query.range : 'all' },
  });
  sendCsv(res, 'studybuddy-audit-log', lines);
});
