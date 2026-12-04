import { collectionRoutes } from '@/lib/resourceRoutes.js';

export const dynamic = 'force-dynamic';

const h = collectionRoutes('attempts');
export const GET = h.GET;
