import { route } from '@/lib/route.js';
import { deleteQuestionItem, getQuestionItem } from '@/lib/admin/questions.js';

export const GET = route({ auth: 'admin' }, getQuestionItem);
export const DELETE = route({ auth: 'admin' }, deleteQuestionItem);
