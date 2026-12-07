import { capabilitiesOf } from '@/lib/aiAccess.js';
import { listAssignments, listEnrollments, listExamSubmissions } from '@/lib/classroom.js';
import { unauthorized } from '@/lib/http.js';
import { RESOURCES } from '@/lib/resources.js';
import { listAll } from '@/lib/resourceStore.js';
import { route } from '@/lib/route.js';
import { getView } from '@/lib/subscriptions.js';
import { findById, publicUser } from '@/lib/users.js';

export const dynamic = 'force-dynamic';

// GET /api/bootstrap — everything the app needs right after sign-in, in one call.
export const GET = route({}, async ({ userId }) => {
  const user = await findById(userId);
  if (!user) throw unauthorized('Your account no longer exists.');
  const names = Object.keys(RESOURCES);
  // Teachers have no student-side data and vice versa; skip collections the role can't use.
  const visible = names.filter((n) => !RESOURCES[n].roles || RESOURCES[n].roles.includes(user.role));
  const lists = await Promise.all(visible.map((n) => listAll(RESOURCES[n], userId)));
  const enrollments = user.role === 'student' ? await listEnrollments(userId) : [];
  const assignments = user.role === 'student' ? await listAssignments(userId) : [];
  const examSubmissions = user.role === 'teacher' ? await listExamSubmissions(userId) : [];
  const subscription = await getView(user.id, user.email);
  const capabilities = await capabilitiesOf(user.id);
  return {
    user: publicUser(user),
    ...Object.fromEntries(names.map((n) => [n, []])),
    ...Object.fromEntries(visible.map((n, i) => [n, lists[i]])),
    enrollments,
    assignments,
    examSubmissions,
    subscription,
    capabilities,
  };
});
