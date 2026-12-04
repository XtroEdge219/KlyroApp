// Preloaded by `npm test` (node --import ./test/setup.mjs).
// - never sends real email: with SMTP off the API returns one-time codes as `devCode`, which tests rely on
// - raises the per-IP auth limit, the suite signs up more accounts in one process than production allows
// - resolves the `@/` import alias the route files use (Next.js does this itself via jsconfig.json)
import { register } from 'node:module';

process.env.SMTP_HOST = '';
process.env.AUTH_RATE_LIMIT = '100000';
process.env.NODE_ENV ??= 'test';

register('./alias-hooks.mjs', import.meta.url);
