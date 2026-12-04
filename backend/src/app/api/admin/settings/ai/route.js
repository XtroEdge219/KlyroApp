import { route } from '@/lib/route.js';
import { aiSettings, updateAiSettings, resetAiSettingsRoute } from '@/lib/admin/settings.js';

export const GET = route({ auth: 'admin' }, aiSettings);
export const PUT = route({ auth: 'admin' }, updateAiSettings);
export const DELETE = route({ auth: 'admin' }, resetAiSettingsRoute);
