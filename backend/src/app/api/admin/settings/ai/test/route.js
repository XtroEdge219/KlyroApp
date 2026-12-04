import { route } from '@/lib/route.js';
import { testAiSettings } from '@/lib/admin/settings.js';

export const POST = route({ auth: 'admin' }, testAiSettings);
