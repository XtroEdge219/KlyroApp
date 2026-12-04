import pg from 'pg';
import { config } from './config.js';

// One pool per server instance, created on first use (kept across hot reloads in `next dev`).
const globalForPool = globalThis;

function createPool() {
  // node-postgres has no SCRAM channel binding, and it warns about libpq-style
  // sslmode aliases; strip both and set TLS verification explicitly.
  const url = new URL(config.databaseUrl);
  const sslDisabled = url.searchParams.get('sslmode') === 'disable';
  url.searchParams.delete('channel_binding');
  url.searchParams.delete('sslmode');

  const pool = new pg.Pool({
    connectionString: url.toString(),
    max: Number(process.env.DB_POOL_MAX) || 8,
    // Serverless instances come and go; don't hold connections open for long.
    idleTimeoutMillis: 10_000,
    connectionTimeoutMillis: 15_000,
    ssl: sslDisabled ? false : { rejectUnauthorized: true },
  });
  pool.on('error', (err) => console.error('[db] idle client error:', err.message));
  return pool;
}

function getPool() {
  globalForPool.__studybuddyPool ??= createPool();
  return globalForPool.__studybuddyPool;
}

/** The shared pool. Same surface as `pg.Pool` for what the app uses; connects lazily. */
export const pool = {
  query: (text, params) => getPool().query(text, params),
  connect: () => getPool().connect(),
  async end() {
    const p = globalForPool.__studybuddyPool;
    globalForPool.__studybuddyPool = undefined;
    if (p) await p.end();
  },
};

export const query = (text, params) => pool.query(text, params);

export async function tx(fn) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const out = await fn(client);
    await client.query('COMMIT');
    return out;
  } catch (e) {
    await client.query('ROLLBACK').catch(() => {});
    throw e;
  } finally {
    client.release();
  }
}
