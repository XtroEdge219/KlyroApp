import { route } from '@/lib/route.js';
import { previewAnnouncement } from '@/lib/admin/announcements.js';

export const POST = route({ auth: 'admin' }, previewAnnouncement);
