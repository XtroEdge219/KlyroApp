import { collectionRoutes } from '@/lib/resourceRoutes.js';

export const dynamic = 'force-dynamic';

const h = collectionRoutes('classes');
export const GET = h.GET;
