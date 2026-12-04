import { route } from '@/lib/route.js';
import { releaseGeneration } from '@/lib/subscriptions.js';

export const dynamic = 'force-dynamic';

// POST /api/subscription/usage/:id/release — the quiz failed; give the generation back.
export const POST = route({ auth: 'user' }, async ({ userId, params }) => ({
  released: await releaseGeneration(userId, params.id),
}));
