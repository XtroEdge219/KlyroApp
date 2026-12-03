import { createApp } from './app.js';
import { config } from './config.js';
import { pool } from './db.js';
import { loadPlans, startPlanSync } from './plans.js';

// Admin-edited plans must be live before the first request.
await loadPlans().catch((e) => console.error('[plans] using the built-in plans:', e.message));
startPlanSync();

const server = createApp().listen(config.port, '0.0.0.0', () => {
  console.log(`StudyBuddy API listening on http://localhost:${config.port}`);
});

async function shutdown(signal) {
  console.log(`${signal} received, shutting down…`);
  server.close(async () => {
    await pool.end().catch(() => {});
    process.exit(0);
  });
  setTimeout(() => process.exit(1), 10_000).unref();
}
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
