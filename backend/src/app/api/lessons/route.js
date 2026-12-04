import { collectionRoutes } from '@/lib/resourceRoutes.js';

export const dynamic = 'force-dynamic';

const h = collectionRoutes('lessons');
export const GET = h.GET;
