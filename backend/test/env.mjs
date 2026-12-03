// Preloaded by `npm test`: never send real email from tests. With SMTP off the API returns one-time
// codes as `devCode`, which the tests rely on (a configured .env must not change that).
process.env.SMTP_HOST = '';
// The suite signs up more accounts in one process than the production per-IP limit allows.
process.env.AUTH_RATE_LIMIT = '100000';
