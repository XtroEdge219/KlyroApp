import { itemRoutes } from '@/lib/resourceRoutes.js';

export const dynamic = 'force-dynamic';

const h = itemRoutes('flashcards');
export const PUT = h.PUT;
export const DELETE = h.DELETE;
