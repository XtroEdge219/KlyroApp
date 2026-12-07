import { SCAN_MAX_BYTES, findScanPage, saveScanPage } from '@/lib/docScans.js';
import { notFound } from '@/lib/http.js';
import { route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

// PUT /api/docs/:id/scans/:page — body is the raw picture (PNG / JPEG / WebP, 2 MB max).
export const PUT = route({ body: 'raw', maxBody: SCAN_MAX_BYTES }, async ({ userId, params, raw }) => {
  const page = await saveScanPage(userId, params.id, params.page, raw);
  return { page };
});

// GET /api/docs/:id/scans/:page — the stored picture (owner only).
export const GET = route({}, async ({ userId, params }) => {
  const a = await findScanPage(userId, params.id, params.page);
  if (!a) throw notFound('No such page.');
  return new Response(a.data, {
    headers: {
      'Content-Type': a.content_type,
      'Cache-Control': 'private, no-cache',
      'X-Content-Type-Options': 'nosniff',
    },
  });
});
