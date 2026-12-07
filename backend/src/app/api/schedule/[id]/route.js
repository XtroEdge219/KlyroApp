import { itemRoutes } from '@/lib/resourceRoutes.js';

export const dynamic = 'force-dynamic';

const h = itemRoutes('schedule');
export const PUT = h.PUT;
export const DELETE = h.DELETE;
