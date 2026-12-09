import { query, tx } from '../db.js';
import { badRequest, cleanText, HttpError, notFound } from '../http.js';
import { pageOf, pageParams, planBucketSql, uuidParam } from './common.js';
import { audit } from './auth.js';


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
export async function previewAnnouncement(req) {
  const { sql, params } = audienceFilter(req.body);
  const { rows } = await query(`SELECT count(*)::int AS n ${FROM} ${sql}`, params);
  return { recipients: rows[0].n };
}

// GET /api/admin/announcements?page=&status=scheduled|sent|cancelled
export async function listAnnouncements(req) {
  const paging = pageParams(req.query);
  const status = ['scheduled', 'sent', 'cancelled'].includes(req.query.status) ? req.query.status : null;
  const [list, counts] = await Promise.all([
    query(
      `SELECT id, title, body, audience, user_id, recipients, admin_email, status, scheduled_at, sent_at, created_at,
              count(*) OVER ()::int AS total
         FROM admin_announcements WHERE ($3::text IS NULL OR status = $3)
        ORDER BY (status = 'scheduled') DESC,
                 -- Scheduled: by when they go out. Sent/cancelled: by when that happened, so a cancelled future one
                 -- doesn't sit above what was just sent.
                 CASE WHEN status = 'scheduled' THEN scheduled_at ELSE COALESCE(sent_at, created_at) END DESC, id DESC
        LIMIT $1 OFFSET $2`,
      [paging.size, paging.offset, status],
    ),
    query("SELECT count(*) FILTER (WHERE status = 'scheduled')::int AS scheduled FROM admin_announcements"),
  ]);
  const rows = list.rows;
  return {
    ...pageOf(
      rows.map((r) => ({
        id: r.id,
        title: r.title,
        body: r.body,
        audience: r.audience,
        userId: r.user_id,
        recipients: r.recipients,
        admin: r.admin_email,
        status: r.status,
        scheduledAt: r.scheduled_at?.toISOString() ?? null,
        sentAt: r.sent_at?.toISOString() ?? null,
        at: r.created_at.toISOString(),
      })),
      rows[0]?.total ?? 0,
      paging,
    ),
    scheduled: counts.rows[0].scheduled,
  };
}

const MAX_SCHEDULE_DAYS = 90;

/** Optional future send time: at least a minute ahead, at most 90 days. null = send now. */
function scheduleOf(value, now = Date.now()) {
  if (value === undefined || value === null || value === '') return null;
  const at = new Date(String(value));
  if (Number.isNaN(at.getTime())) throw badRequest('Choose a valid date and time to send it.', 'invalid_field');
  if (at.getTime() < now + 60_000) throw badRequest('The send time must be in the future. To send it now, clear the schedule.', 'invalid_field');
  if (at.getTime() > now + MAX_SCHEDULE_DAYS * 86_400_000) {
    throw badRequest(`Announcements can be scheduled up to ${MAX_SCHEDULE_DAYS} days ahead.`, 'invalid_field');
  }
  return at;
}

/**
 * Writes the in-app notifications for announcement [id] and marks it sent. Who receives it is decided now,
 * so a scheduled announcement reaches the people who match its audience at send time.
 */
async function deliver(db, id, { title, body, audience, userId }) {
  const { sql, params } = audienceFilter({ audience, userId });
  const n = params.length;
  // Parameters of the audience filter come first ($1 = user id when it applies).
  const sent = await db.query(
    `INSERT INTO notifications (user_id, id, title, body)
     SELECT u.id, 'adm-' || $${n + 1}::text, $${n + 2}, $${n + 3} ${FROM} ${sql}
     ON CONFLICT (user_id, id) DO NOTHING`,
    [...params, String(id), title, body],
  );
  await db.query("UPDATE admin_announcements SET recipients = $2, status = 'sent', sent_at = now() WHERE id = $1", [id, sent.rowCount]);
  return sent.rowCount;
}

// POST /api/admin/announcements — { title, body, audience, userId?, scheduledAt? }
// Lands in each recipient's in-app notification list the next time the app loads it. With scheduledAt it waits
// until then (sent by the maintenance job, src/lib/maintenance.js).
export async function sendAnnouncement(req) {
  const title = cleanText(req.body.title, 'Title', { max: 120, required: true });
  const body = cleanText(req.body.body, 'Message', { max: 1000 });
  const { audience, params } = audienceFilter(req.body);
  const userId = audience === 'user' ? params[0] : null;
  const scheduledAt = scheduleOf(req.body.scheduledAt);

  return tx(async (db) => {
    if (userId) {
      const found = await db.query('SELECT 1 FROM users WHERE id = $1', [userId]);
      if (!found.rowCount) throw notFound('No such user.');
    }
    const { rows } = await db.query(
      `INSERT INTO admin_announcements (title, body, audience, user_id, admin_email, status, scheduled_at)
       VALUES ($1,$2,$3,$4,$5,$6,$7) RETURNING id`,
      [title, body, audience, userId, req.admin.email, scheduledAt ? 'scheduled' : 'sent', scheduledAt],
    );
    const id = rows[0].id;
    if (scheduledAt) {
      await audit(
        req,
        'announcement.schedule',
        { type: 'announcement', id: String(id), label: title, details: { audience, scheduledAt: scheduledAt.toISOString() } },
        db,
      );
      return { id, status: 'scheduled', scheduledAt: scheduledAt.toISOString(), recipients: 0 };
    }
    const recipients = await deliver(db, id, { title, body, audience, userId });
    await audit(req, 'announcement.send', { type: 'announcement', id: String(id), label: title, details: { audience, recipients } }, db);
    return { id, status: 'sent', recipients };
  }); // the route answers 201
}

// DELETE /api/admin/announcements/:id — cancels a scheduled announcement (sent ones can't be unsent).
export async function cancelAnnouncement(req) {
  const id = Number(req.params.id);
  if (!Number.isSafeInteger(id) || id < 1) throw notFound('No such announcement.');
  return tx(async (db) => {
    const { rows } = await db.query('SELECT * FROM admin_announcements WHERE id = $1 FOR UPDATE', [id]);
    const a = rows[0];
    if (!a) throw notFound('No such announcement.');
    if (a.status !== 'scheduled') {
      throw new HttpError(409, a.status === 'sent' ? 'This announcement was already sent.' : 'This announcement was already cancelled.', 'not_scheduled');
    }
    await db.query("UPDATE admin_announcements SET status = 'cancelled' WHERE id = $1", [id]);
    await audit(req, 'announcement.cancel', { type: 'announcement', id: String(id), label: a.title }, db);
    return { ok: true };
  });
}

/** Sends every scheduled announcement whose time has come (up to 20 per run). Called by the maintenance job. */
export async function sendDueAnnouncements() {
  let sent = 0;
  for (let i = 0; i < 20; i++) {
    const done = await tx(async (db) => {
      // SKIP LOCKED: another instance sending at the same moment moves on instead of waiting, and nothing is sent twice.
      const { rows } = await db.query(
        `SELECT * FROM admin_announcements WHERE status = 'scheduled' AND scheduled_at <= now()
          ORDER BY scheduled_at LIMIT 1 FOR UPDATE SKIP LOCKED`,
      );
      const a = rows[0];
      if (!a) return false;
      const recipients = await deliver(db, a.id, { title: a.title, body: a.body, audience: a.audience, userId: a.user_id });
      await audit(
        { admin: { id: null, email: a.admin_email }, ip: '' },
        'announcement.send',
        { type: 'announcement', id: String(a.id), label: a.title, details: { audience: a.audience, recipients, scheduled: true } },
        db,
      );
      return true;
    });
    if (!done) break;
    sent += 1;
  }
  return { sent };
}
