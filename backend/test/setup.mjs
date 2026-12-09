// Preloaded by `npm test` (node --import ./test/setup.mjs).
// - never sends real email: with SMTP off the API returns one-time codes as `devCode`, which tests rely on
// - raises the per-IP auth limit, the suite signs up more accounts in one process than production allows
// - resolves the `@/` import alias the route files use (Next.js does this itself via jsconfig.json)
// - keeps test accounts out of the real database: TEST_DATABASE_URL wins, and a remote DATABASE_URL is
//   refused (tests sign up hundreds of accounts; a killed run leaves them in the admin panel)
import { register } from 'node:module';

if (process.env.TEST_DATABASE_URL) process.env.DATABASE_URL = process.env.TEST_DATABASE_URL;
const dbHost = (() => {
  try { return new URL(process.env.DATABASE_URL ?? '').hostname; } catch { return ''; }
})();
if (dbHost && !['localhost', '127.0.0.1', '::1'].includes(dbHost) && !process.env.TEST_DATABASE_URL
    && process.env.ALLOW_SHARED_TEST_DB !== '1') {
  console.error(`Refusing to run the tests against ${dbHost}: they create accounts in that database.\n`
    + 'Set TEST_DATABASE_URL in backend/.env to a separate database (a local Postgres or a Neon branch),\n'
    + 'and create its tables once with `DATABASE_URL=<that url> npm run migrate`. ALLOW_SHARED_TEST_DB=1 overrides this check.');
  process.exit(1);
}

process.env.SMTP_HOST = '';
// AI tests stub the provider by URL and expect a chat-completions provider; the real one in .env must never be called.
process.env.AI_BASE_URL = 'https://ai-provider.test/v1';
process.env.AI_API_KEY = '';
process.env.AI_MODEL = 'test-model';
process.env.AUTH_RATE_LIMIT = '100000';
// Background jobs (scheduled announcements, retention) would race the tests; tests call them directly.
process.env.MAINTENANCE_AUTO = 'false';
process.env.ADMIN_IP_ALLOWLIST = '';
process.env.NODE_ENV ??= 'test';

register('./alias-hooks.mjs', import.meta.url);
