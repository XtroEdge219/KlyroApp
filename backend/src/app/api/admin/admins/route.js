import { json, route } from '@/lib/route.js';
import { createAdmin, listAdmins } from '@/lib/admin/admins.js';

export const GET = route({ auth: 'admin' }, listAdmins);
export const POST = route({ auth: 'admin' }, async (ctx) => json(await createAdmin(ctx), 201));
