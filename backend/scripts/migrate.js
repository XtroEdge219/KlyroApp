import { readFile } from 'node:fs/promises';
import { pool } from '../src/db.js';

const sql = await readFile(new URL('../src/schema.sql', import.meta.url), 'utf8');
await pool.query(sql);
const { rows } = await pool.query(
  "SELECT table_name FROM information_schema.tables WHERE table_schema='public' ORDER BY 1",
);
console.log('Schema ready. Tables:', rows.map((r) => r.table_name).join(', '));
await pool.end();
