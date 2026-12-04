import { json, route } from '@/lib/route.js';
import { listAnnouncements, sendAnnouncement } from '@/lib/admin/announcements.js';

export const GET = route({ auth: 'admin' }, listAnnouncements);
export const POST = route({ auth: 'admin' }, async (ctx) => json(await sendAnnouncement(ctx), 201));
