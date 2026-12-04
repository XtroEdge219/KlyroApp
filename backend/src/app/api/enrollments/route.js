import { joinClass, listEnrollments } from '@/lib/classroom.js';
import { json, route } from '@/lib/route.js';

export const dynamic = 'force-dynamic';

export const GET = route({ roles: ['student'] }, async ({ userId }) => ({ items: await listEnrollments(userId) }));

// POST /api/enrollments { code } — join a class with the teacher's code.
export const POST = route(
  {
    roles: ['student'],
    limits: [
      {
        key: (ctx) => `join:${ctx.userId}`,
        limit: 20,
        windowSeconds: 15 * 60,
        message: 'Too many tries. Wait a few minutes.',
      },
    ],
  },
  async ({ userId, body }) => json(await joinClass(userId, body.code), 201),
);
