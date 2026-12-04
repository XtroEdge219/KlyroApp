import { collectionRoutes } from '@/lib/resourceRoutes.js';

export const dynamic = 'force-dynamic';

const h = collectionRoutes('chat');
export const GET = h.GET;
export const DELETE = h.DELETE;
