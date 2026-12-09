import { unauthorized } from '@/lib/http.js';
import { runMaintenance } from '@/lib/maintenance.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

// GET /api/cron/maintenance — Vercel Cron (vercel.json) sends `Authorization: Bearer $CRON_SECRET`.
// Without CRON_SECRET the route is off: housekeeping then runs only after ordinary requests.
export const GET = route({ auth: false, body: 'none' }, async ({ req }) => {
  const secret = process.env.CRON_SECRET;
  if (!secret || req.headers.get('authorization') !== `Bearer ${secret}`) throw unauthorized('Not allowed.', 'unauthorized');
  return { ok: true, ran: await runMaintenance() };
});
