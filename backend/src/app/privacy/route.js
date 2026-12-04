import { legalPage } from '@/lib/legal.js';

export const dynamic = 'force-dynamic';

export const GET = () =>
  new Response(legalPage('privacy'), {
    headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'public, max-age=3600' },
  });
