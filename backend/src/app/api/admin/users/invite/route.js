import { json, route } from '@/lib/route.js';
import { inviteUser } from '@/lib/admin/users.js';

export const POST = route({ auth: 'admin', limits: [{ key: (ctx) => `admin-invite:${ctx.admin.id}`, limit: 30, windowSeconds: 3600, message: 'Too many invitations. Try again later.' }] }, async (ctx) => json(await inviteUser(ctx), 201));
