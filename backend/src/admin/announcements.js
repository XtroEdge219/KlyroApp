import { Router } from 'express';
import { query, tx } from '../db.js';
import { badRequest, cleanText, notFound } from '../http.js';
import { pageOf, pageParams, planBucketSql, uuidParam } from './common.js';
import { audit } from './auth.js';

export const announcementsRouter = Router();

const AUDIENCES = {
  all: '',
  students: "AND u.role = 'student'",
  teachers: "AND u.role = 'teacher'",
  free: `AND ${planBucketSql()} = 'free'`,
  trial: `AND ${planBucketSql()} = 'trial'`,
  paid: `AND ${planBucketSql()} NOT IN ('free','trial')`,
};

/** Who gets it: verified, non-suspended accounts matching the audience. */
function audienceFilter(body) {
  const audience = String(body.audience ?? '');
  if (audience === 'user') {
    return { audience, sql: 'AND u.id = $1', params: [uuidParam(body.userId)] };
  }
  if (!(audience in AUDIENCES)) throw badRequest('Choose who should receive this.', 'invalid_field');
  return { audience, sql: AUDIENCES[audience], params: [] };
}

const FROM = `FROM users u LEFT JOIN subscriptions s ON s.user_id = u.id
   WHERE u.email_verified AND u.suspended_at IS NULL`;

// POST /api/admin/announcements/preview — { audience, userId? } → how many people it would reach.
announcementsRouter.post('/announcements/preview', async (req, res) => {
  const { sql, params } = audienceFilter(req.body);
  const { rows } = await query(`SELECT count(*)::int AS n ${FROM} ${sql}`, params);
  res.json({ recipients: rows[0].n });
});

// GET /api/admin/announcements?page=
announcementsRouter.get('/announcements', async (req, res) => {
  const paging = pageParams(req.query);
  const { rows } = await query(
    `SELECT id, title, body, audience, recipients, admin_email, created_at, count(*) OVER ()::int AS total
       FROM admin_announcements ORDER BY created_at DESC, id DESC LIMIT $1 OFFSET $2`,
    [paging.size, paging.offset],
  );
  res.json(
    pageOf(
      rows.map((r) => ({
        id: r.id,
        title: r.title,
        body: r.body,
        audience: r.audience,
        recipients: r.recipients,
        admin: r.admin_email,
        at: r.created_at.toISOString(),
      })),
      rows[0]?.total ?? 0,
      paging,
    ),
  );
});

// POST /api/admin/announcements — { title, body, audience, userId? }
// Lands in each recipient's in-app notification list the next time the app loads it.
announcementsRouter.post('/announcements', async (req, res) => {
  const title = cleanText(req.body.title, 'Title', { max: 120, required: true });
  const body = cleanText(req.body.body, 'Message', { max: 1000 });
  const { audience, sql, params } = audienceFilter(req.body);

  const result = await tx(async (db) => {
    if (audience === 'user') {
      const found = await db.query('SELECT 1 FROM users WHERE id = $1', params);
      if (!found.rowCount) throw notFound('No such user.');
    }
    const { rows } = await db.query(
      `INSERT INTO admin_announcements (title, body, audience, admin_email) VALUES ($1,$2,$3,$4) RETURNING id`,
      [title, body, audience, req.admin.email],
    );
    const id = rows[0].id;
    // Parameters of the audience filter come first ($1 = user id when it applies).
    const n = params.length;
    const sent = await db.query(
      `INSERT INTO notifications (user_id, id, title, body)
       SELECT u.id, 'adm-' || $${n + 1}::text, $${n + 2}, $${n + 3} ${FROM} ${sql}`,
      [...params, String(id), title, body],
    );
    await db.query('UPDATE admin_announcements SET recipients = $2 WHERE id = $1', [id, sent.rowCount]);
    await audit(
      req,
      'announcement.send',
      { type: 'announcement', id: String(id), label: title, details: { audience, recipients: sent.rowCount } },
      db,
    );
    return { id, recipients: sent.rowCount };
  });
  res.status(201).json(result);
});
