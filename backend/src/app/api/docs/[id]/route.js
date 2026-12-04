import { itemRoutes } from '@/lib/resourceRoutes.js';

export const dynamic = 'force-dynamic';

const h = itemRoutes('docs');
export const PUT = h.PUT;
export const DELETE = h.DELETE;
