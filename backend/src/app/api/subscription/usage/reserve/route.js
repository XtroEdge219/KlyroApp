import { json, route } from '@/lib/route.js';
import { reserveGeneration } from '@/lib/subscriptions.js';
import { subscriptionLimit } from '../../_shared.js';

export const dynamic = 'force-dynamic';

// POST /api/subscription/usage/reserve { questionCount, difficulty, files: [{kind, bytes}], regenerate?, kind?: 'quiz'|'set' }
export const POST = route({ auth: 'user', limits: subscriptionLimit }, async ({ userId, body }) => {
  const { questionCount, difficulty, files, regenerate, kind } = body;
  return json(await reserveGeneration(userId, { questionCount, difficulty, files, regenerate, kind }), 201);
});
