// The separate database `npm test` uses, so tests never touch the live one.
//   node scripts/test-db.mjs ensure   start the local cluster if needed, create the database, load db/schema.sql (runs before `npm test`)
//   node scripts/test-db.mjs stop     stop the local cluster
// TEST_DATABASE_URL picks the database. When it points at localhost and TEST_PG_DATA names a data folder, the cluster is
// created there on first use (initdb, trust auth, localhost only) and started on the URL's port. PG_BIN overrides where
// the PostgreSQL programs are found (default: the newest C:\Program Files\PostgreSQL\<n>\bin, else the PATH).
import { spawnSync } from 'node:child_process';
import { existsSync, readdirSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import pg from 'pg';

const url = process.env.TEST_DATABASE_URL;
const dataDir = process.env.TEST_PG_DATA;
const cmd = process.argv[2] ?? 'ensure';

if (!url) {
  console.log('TEST_DATABASE_URL is not set: skipping the test database (setup.mjs will explain).');
  process.exit(0);
}
const target = new URL(url);
const local = ['localhost', '127.0.0.1', '::1'].includes(target.hostname);
const port = target.port || '5432';
const user = decodeURIComponent(target.username || 'postgres');
const dbName = target.pathname.replace(/^\//, '');

function pgBin() {
  if (process.env.PG_BIN) return process.env.PG_BIN;
  const root = 'C:/Program Files/PostgreSQL';
  if (existsSync(root)) {
    const versions = readdirSync(root).filter((v) => /^\d+$/.test(v) && existsSync(join(root, v, 'bin', 'pg_ctl.exe')));
    versions.sort((a, b) => Number(b) - Number(a));
    if (versions.length) return join(root, versions[0], 'bin');
  }
  return '';
}
const tool = (name) => (pgBin() ? join(pgBin(), process.platform === 'win32' ? `${name}.exe` : name) : name);

function run(name, args) {
  const r = spawnSync(tool(name), args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
  if (r.error) throw new Error(`${name} could not run: ${r.error.message}. Set PG_BIN to PostgreSQL's bin folder.`);
  return r;
}

const ready = () => run('pg_isready', ['-h', 'localhost', '-p', port, '-q']).status === 0;

function startCluster() {
  if (!existsSync(join(dataDir, 'PG_VERSION'))) {
    console.log(`Creating a test cluster in ${dataDir}…`);
    const init = run('initdb', ['-D', dataDir, '-U', user, '--auth=trust', '-E', 'UTF8', '--locale=C']);
    if (init.status !== 0) throw new Error(`initdb failed:\n${init.stderr}`);
  }
  // pg_ctl keeps the server's output pipes open, so let it own a log file and detach.
  const log = join(dataDir, '..', 'pgtest.log');
  const r = spawnSync(tool('pg_ctl'), ['-D', dataDir, '-l', log, '-o', `-p ${port} -c listen_addresses=localhost`, '-w', 'start'], { stdio: 'ignore', timeout: 60_000 });
  if (!ready()) throw new Error(`The test database did not start (pg_ctl exit ${r.status}). See ${log}.`);
  console.log(`Test database server running on localhost:${port}.`);
}

async function ensure() {
  if (local && !ready()) {
    if (!dataDir) throw new Error(`Nothing is listening on localhost:${port}. Start your Postgres, or set TEST_PG_DATA so the tests can run their own.`);
    startCluster();
  }
  if (local) {
    const admin = new pg.Client({ host: 'localhost', port: Number(port), user, database: 'postgres', password: target.password || undefined });
    await admin.connect();
    const { rowCount } = await admin.query('SELECT 1 FROM pg_database WHERE datname = $1', [dbName]);
    if (!rowCount) {
      await admin.query(`CREATE DATABASE "${dbName.replace(/"/g, '""')}"`);
      console.log(`Created database ${dbName}.`);
    }
    await admin.end();
  }
  const u = new URL(url);
  const sslOff = u.searchParams.get('sslmode') === 'disable' || local;
  u.searchParams.delete('sslmode');
  u.searchParams.delete('channel_binding');
  const client = new pg.Client({ connectionString: u.toString(), ssl: sslOff ? false : { rejectUnauthorized: true } });
  await client.connect();
  await client.query(await readFile(new URL('../db/schema.sql', import.meta.url), 'utf8'));
  await client.end();
  console.log(`Test database ${dbName} on ${target.hostname}:${port} is ready.`);
}

try {
  if (cmd === 'ensure') await ensure();
  else if (cmd === 'stop') {
    if (!dataDir) throw new Error('TEST_PG_DATA is not set.');
    run('pg_ctl', ['-D', dataDir, '-m', 'fast', 'stop']);
    console.log('Test database server stopped.');
  } else throw new Error(`Unknown command "${cmd}". Use ensure or stop.`);
} catch (e) {
  console.error(e.message);
  process.exit(1);
}
