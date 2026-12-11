import { route } from '@/lib/route.js';
import { deleteLibraryDoc, getLibraryDoc } from '@/lib/admin/library.js';

export const GET = route({ auth: 'admin' }, getLibraryDoc);
export const DELETE = route({ auth: 'admin' }, deleteLibraryDoc);
