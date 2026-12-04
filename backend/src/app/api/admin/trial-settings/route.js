import { route } from '@/lib/route.js';
import { updateTrialSettings } from '@/lib/admin/plans.js';

export const PUT = route({ auth: 'admin' }, updateTrialSettings);
