import { collectionRoutes } from '@/lib/resourceRoutes.js';

export const dynamic = 'force-dynamic';

const h = collectionRoutes('docs');
export const GET = h.GET;
