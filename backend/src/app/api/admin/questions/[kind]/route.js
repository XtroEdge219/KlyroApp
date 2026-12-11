import { route } from '@/lib/route.js';
import { listQuestions } from '@/lib/admin/questions.js';

export const GET = route({ auth: 'admin' }, listQuestions);
