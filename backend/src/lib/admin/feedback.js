import { query, tx } from '../db.js';
import { badRequest, cleanText, HttpError, notFound } from '../http.js';
import { CATEGORIES } from '../feedback.js';
import { audit } from './auth.js';
import { containsPattern, pageOf, pageParams, uuidParam } from './common.js';

// The panel's Feedback inbox: messages people sent from the app, their status, and replies.

const STATUSES = ['new', 'read', 'resolved'];

const view = (r) => ({
  id: r.id,
  userId: r.user_id,
  email: r.email,
  name: r.name,
  role: r.role,
  category: r.category,
  message: r.message,
  appVersion: r.app_version,
  platform: r.platform,
  status: r.status,
  reply: r.reply,
  repliedAt: r.replied_at?.toISOString() ?? null,
  repliedBy: r.replied_by,
  at: r.created_at.toISOString(),
  accountDeleted: !r.user_id,
});

// GET /api/admin/feedback?status=&category=&q=&page=
export async function listFeedback(req) {
  const paging = pageParams(req.query, { def: 20 });
  const status = STATUSES.includes(req.query.status) ? req.query.status : null;
  const category = CATEGORIES.includes(req.query.category) ? req.query.category : null;
  const q = String(req.query.q ?? '').trim() ? containsPattern(req.query.q) : null;
  const [list, counts] = await Promise.all([
    query(
      `SELECT *, count(*) OVER ()::int AS total FROM feedback
        WHERE ($3::text IS NULL OR status = $3) AND ($4::text IS NULL OR category = $4)
          AND ($5::text IS NULL OR message ILIKE $5 OR email ILIKE $5 OR name ILIKE $5)
        ORDER BY (status = 'new') DESC, created_at DESC, id LIMIT $1 OFFSET $2`,
      [paging.size, paging.offset, status, category, q],
    ),
    query(
      `SELECT count(*)::int AS total,
              count(*) FILTER (WHERE status = 'new')::int AS new,
              count(*) FILTER (WHERE status = 'read')::int AS read,
              count(*) FILTER (WHERE status = 'resolved')::int AS resolved,
              count(*) FILTER (WHERE category = 'bug' AND status <> 'resolved')::int AS "openBugs"
         FROM feedback`,
    ),
  ]);
  return { ...pageOf(list.rows.map(view), list.rows[0]?.total ?? 0, paging), summary: counts.rows[0] };
}

async function load(db, id) {
  const { rows } = await db.query('SELECT * FROM feedback WHERE id = $1 FOR UPDATE', [uuidParam(id)]);
  if (!rows[0]) throw notFound('No such message.');
  return rows[0];
}

const target = (f, details) => ({ type: 'feedback', id: f.id, label: f.email || 'deleted account', details });

// PATCH /api/admin/feedback/:id — { status }
export async function updateFeedback(req) {
  const status = String(req.body.status ?? '');
  if (!STATUSES.includes(status)) throw badRequest('Unknown status.', 'invalid_field');
  return tx(async (db) => {
    const f = await load(db, req.params.id);
    if (f.status === status) return { item: view(f) };
    const { rows } = await db.query('UPDATE feedback SET status = $2, updated_at = now() WHERE id = $1 RETURNING *', [f.id, status]);
    // Opening a message marks it read; only the deliberate changes are worth an audit entry.
    if (!(f.status === 'new' && status === 'read')) await audit(req, 'feedback.status', target(f, { from: f.status, to: status }), db);
    return { item: view(rows[0]) };
  });
}

// POST /api/admin/feedback/:id/reply — { message } → sent to the person as an in-app notification; marks it resolved.
export async function replyFeedback(req) {
  const message = cleanText(req.body.message, 'Reply', { max: 1000, required: true });
  return tx(async (db) => {
    const f = await load(db, req.params.id);
    if (!f.user_id) throw new HttpError(409, 'This account was deleted, so the reply can’t be delivered.', 'account_deleted');
    const { rows } = await db.query(
      `UPDATE feedback SET reply = $2, replied_at = now(), replied_by = $3, status = 'resolved', updated_at = now()
        WHERE id = $1 RETURNING *`,
      [f.id, message, req.admin.email],
    );
    // One notification per message; replying again updates it and shows it as unread.
    await db.query(
      `INSERT INTO notifications (user_id, id, title, body) VALUES ($1, $2, $3, $4)
       ON CONFLICT (user_id, id) DO UPDATE SET body = EXCLUDED.body, title = EXCLUDED.title, read = false, created_at = now()`,
      [f.user_id, `fb-${f.id}`, 'Reply to your feedback', message],
    );
    await audit(req, 'feedback.reply', target(f, { category: f.category }), db);
    return { item: view(rows[0]) };
  });
}
