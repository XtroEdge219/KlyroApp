import { listScanPages, removeScanPages } from '@/lib/docScans.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

// GET /api/docs/:id/scans — which pages of a scanned item are stored.
export const GET = route({}, async ({ userId, params }) => ({ pages: await listScanPages(userId, params.id) }));

// DELETE /api/docs/:id/scans — drop the stored pictures (the item and its text stay).
export const DELETE = route({ body: 'none' }, async ({ userId, params }) => {
  await removeScanPages(userId, params.id);
  return { ok: true };
});
