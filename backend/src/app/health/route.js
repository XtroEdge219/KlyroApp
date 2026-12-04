import { pool } from '@/lib/db.js';

export const dynamic = 'force-dynamic';

export async function GET() {
  try {
    await pool.query('SELECT 1');
    return Response.json({ status: 'ok' }, { headers: { 'Cache-Control': 'no-store' } });
  } catch {
    return Response.json({ status: 'database_unreachable' }, { status: 503, headers: { 'Cache-Control': 'no-store' } });
  }
}
