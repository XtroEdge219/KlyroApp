import { query } from './db.js';
import { RESOURCES } from './resources.js';
import { deleteResource, listAll, upsertResource } from './resourceStore.js';
import { route } from './route.js';

// Route-handler sets for the per-user collections described in resources.js. The route files under
// src/app/api/<name>/ only pick the collection:
//   const h = collectionRoutes('docs'); export const GET = h.GET;

/** GET /api/<name> — everything the caller owns in this collection. */
export function collectionRoutes(name) {
  const def = RESOURCES[name];
  const opts = { roles: def.roles };
  const routes = {
    GET: route(opts, async ({ userId }) => ({ items: await listAll(def, userId) })),
  };
  if (name === 'chat') {
    // DELETE /api/chat?docId=<id> clears one conversation ('' = general chat).
    routes.DELETE = route(opts, async ({ userId, query: q }) => {
      const docId = typeof q.docId === 'string' ? q.docId : '';
      await query('DELETE FROM chat_messages WHERE user_id = $1 AND doc_id = $2', [userId, docId]);
      return { ok: true };
    });
  }
  return routes;
}

/** PUT (upsert) and DELETE /api/<name>/:id. */
export function itemRoutes(name) {
  const opts = { roles: RESOURCES[name].roles };
  return {
    PUT: route(opts, ({ userId, params, body }) => upsertResource(name, userId, params.id, body)),
    DELETE: route(opts, async ({ userId, params }) => {
      await deleteResource(name, userId, params.id);
      return { ok: true };
    }),
  };
}

/** POST /api/notifications/read-all */
export const readAllNotifications = route({}, async ({ userId }) => {
  await query('UPDATE notifications SET read = true WHERE user_id = $1', [userId]);
  return { ok: true };
});
