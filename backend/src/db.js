import pg from 'pg';
import { config } from './config.js';

// node-postgres has no SCRAM channel binding, and it warns about libpq-style
// sslmode aliases; strip both and set TLS verification explicitly.
const url = new URL(config.databaseUrl);
const sslDisabled = url.searchParams.get('sslmode') === 'disable';
url.searchParams.delete('channel_binding');
url.searchParams.delete('sslmode');

export const pool = new pg.Pool({
  connectionString: url.toString(),
  max: 10,
  idleTimeoutMillis: 30_000,
  connectionTimeoutMillis: 15_000,
  ssl: sslDisabled ? false : { rejectUnauthorized: true },
});

pool.on('error', (err) => console.error('[db] idle client error:', err.message));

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
