import { query, tx } from '../db.js';
import { badRequest } from '../http.js';
import { getRetention, maintenanceStatus, runMaintenance, saveRetention } from '../maintenance.js';
import { audit } from './auth.js';

// Admin side of housekeeping: the retention setting, "run now", and removing the accounts the automated
// tests create (…@studybuddy.test; a killed test run leaves them behind).

const TEST_DOMAIN = '%@studybuddy.test';

async function testAccounts(adminId) {
  const { rows } = await query(
    `SELECT (SELECT count(*)::int FROM users WHERE lower(email) LIKE $1) AS users,
            (SELECT count(*)::int FROM admins WHERE lower(email) LIKE $1 AND id <> $2) AS admins`,
    [TEST_DOMAIN, adminId],
  );
  return rows[0];
}

async function aiUsageStats(days) {
  const { rows } = await query(
    `SELECT count(*)::int AS total, min(created_at) AS oldest,
            count(*) FILTER (WHERE $1 > 0 AND created_at < now() - make_interval(days => $1))::int AS expired
       FROM ai_usage_events`,
    [days],
  );
  return { total: rows[0].total, oldest: rows[0].oldest?.toISOString() ?? null, overdue: rows[0].expired };
}

// GET /api/admin/maintenance
export async function maintenanceView(ctx) {
  const retention = await getRetention();
  const [jobs, test, aiUsage, scheduled] = await Promise.all([
    maintenanceStatus(),
    testAccounts(ctx.admin.id),
    aiUsageStats(retention.aiUsageDays),
    query("SELECT count(*)::int AS n, min(scheduled_at) AS next FROM admin_announcements WHERE status = 'scheduled'"),
  ]);
  return {
    retention,
    jobs,
    aiUsage,
    testAccounts: test,
    scheduledAnnouncements: { count: scheduled.rows[0].n, next: scheduled.rows[0].next?.toISOString() ?? null },
    cron: Boolean(process.env.CRON_SECRET),
  };
}

// PUT /api/admin/maintenance — { aiUsageDays }
export async function updateMaintenance(ctx) {
  const before = await getRetention();
  const retention = await saveRetention(ctx.body.aiUsageDays, ctx.admin.email);
  if (retention.aiUsageDays !== before.aiUsageDays || before.source !== 'panel') {
    await audit(ctx, 'settings.retention.update', {
      type: 'settings',
      label: 'Data retention',
      details: { aiUsageDays: retention.aiUsageDays, was: before.aiUsageDays },
    });
  }
  return maintenanceView(ctx);
}

// POST /api/admin/maintenance/run — runs every job now.
export async function runMaintenanceNow(ctx) {
  const results = await runMaintenance({ force: true });
  await audit(ctx, 'maintenance.run', { type: 'settings', label: 'Maintenance', details: results });
  return { results, ...(await maintenanceView(ctx)) };
}

// POST /api/admin/maintenance/test-accounts — { confirm: 'DELETE' }: removes …@studybuddy.test users (all their data
// cascades) and test admins other than the caller.
export async function deleteTestAccounts(ctx) {
  if (ctx.body.confirm !== 'DELETE') throw badRequest('Type DELETE to confirm.', 'confirm_mismatch');
  const removed = await tx(async (db) => {
    const users = await db.query('DELETE FROM users WHERE lower(email) LIKE $1', [TEST_DOMAIN]);
    const admins = await db.query('DELETE FROM admins WHERE lower(email) LIKE $1 AND id <> $2', [TEST_DOMAIN, ctx.admin.id]);
    const out = { users: users.rowCount, admins: admins.rowCount };
    await audit(ctx, 'maintenance.test_accounts', { type: 'settings', label: 'Test accounts', details: out }, db);
    return out;
  });
  return { removed, ...(await maintenanceView(ctx)) };
}
