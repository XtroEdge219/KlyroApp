import { route } from '@/lib/route.js';
import { deleteAppError, getAppError, updateAppError } from '@/lib/admin/appErrors.js';

export const GET = route({ auth: 'admin' }, getAppError);
export const PATCH = route({ auth: 'admin' }, updateAppError);
export const DELETE = route({ auth: 'admin' }, deleteAppError);
