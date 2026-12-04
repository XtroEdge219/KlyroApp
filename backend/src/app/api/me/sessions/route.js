import { describeDevice } from '@/lib/devices.js';
import { route } from '@/lib/route.js';
import { listSessions } from '@/lib/security.js';

export const dynamic = 'force-dynamic';

// GET /api/me/sessions — devices currently signed in to this account.
export const GET = route({}, async ({ userId, sessionId }) => {
  const rows = await listSessions(userId);
  return {
    items: rows.map((r) => ({
      id: r.session_id,
      device: describeDevice(r.user_agent),
      createdAt: r.created_at.toISOString(),
      lastUsedAt: r.last_used_at.toISOString(),
      current: r.session_id === sessionId,
    })),
  };
});
