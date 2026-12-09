import { route } from '@/lib/route.js';
import { cancelAnnouncement } from '@/lib/admin/announcements.js';

/** DELETE /api/admin/announcements/:id: cancels a scheduled announcement. */
export const DELETE = route({ auth: 'admin' }, cancelAnnouncement);
