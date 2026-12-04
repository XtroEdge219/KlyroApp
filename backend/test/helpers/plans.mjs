// The dev database can hold plan overrides saved from the admin panel (app_settings key 'plans').
// Tests that assume the built-in catalogue call stashPlanOverrides() in before() and the returned
// restore() in after(), so the stored row is put back exactly as it was.
// Modules are imported lazily: some tests set env vars at the top of the file, and loading config here
// first would read them too early.

export async function stashPlanOverrides() {
  const { pool } = await import('../../src/lib/db.js');
  const { loadPlans } = await import('../../src/lib/plans.js');
  const { rows } = await pool.query("SELECT value, updated_at, updated_by FROM app_settings WHERE key = 'plans'");
  const saved = rows[0] ?? null;
  if (saved) {
    await pool.query("DELETE FROM app_settings WHERE key = 'plans'");
    await loadPlans();
  }
  return async function restore() {
    if (!saved) return;
    await pool.query(
      `INSERT INTO app_settings (key, value, updated_at, updated_by) VALUES ('plans', $1, $2, $3)
       ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at, updated_by = EXCLUDED.updated_by`,
      [saved.value, saved.updated_at, saved.updated_by],
    );
    await loadPlans();
  };
}
