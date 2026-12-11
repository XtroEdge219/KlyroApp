import { query, tx } from '../db.js';
import { badRequest, notFound } from '../http.js';
import { audit } from './auth.js';
import { containsPattern, intField, pageOf, pageParams, uuidParam } from './common.js';

// The panel's Library page: what people added to their study library (files, notes, links, scans), for support and
// moderation. Admins can read the stored text, look at scanned pages and remove an item (audited).

const KINDS = ['pdf', 'image', 'note', 'link'];

const docId = (value) => {
  const id = String(value ?? '');
  if (!id || id.length > 200) throw notFound('No such library item.');
  return id;
};

// GET /api/admin/library?q=&kind=&owner=&page=
export async function listLibrary(req) {
  const params = [];
  const where = [];
  if (typeof req.query.q === 'string' && req.query.q.trim()) {
    params.push(containsPattern(req.query.q));
    const p = `$${params.length}`;
    where.push(`(d.title ILIKE ${p} OR d.subject ILIKE ${p} OR u.email ILIKE ${p} OR u.name ILIKE ${p})`);
  }
  if (KINDS.includes(req.query.kind)) {
    params.push(req.query.kind);
    where.push(`d.kind = $${params.length}`);
  }
  if (req.query.owner) {
    params.push(uuidParam(req.query.owner));
    where.push(`d.user_id = $${params.length}`);
  }
  const paging = pageParams(req.query, { def: 20 });
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT d.user_id, d.id, d.title, d.subject, d.kind, d.pages, d.created_at, length(d.content)::int AS chars,
            u.email, u.name,
            (SELECT count(*)::int FROM doc_scans s WHERE s.user_id = d.user_id AND s.doc_id = d.id) AS scans,
            count(*) OVER ()::int AS total
       FROM library_docs d JOIN users u ON u.id = d.user_id
      ${where.length ? `WHERE ${where.join(' AND ')}` : ''}
      ORDER BY d.created_at DESC, d.id
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return pageOf(
    rows.map((r) => ({
      ownerId: r.user_id,
      id: r.id,
      title: r.title,
      subject: r.subject,
      kind: r.kind,
      pages: r.pages,
      chars: r.chars,
      scans: r.scans,
      owner: { id: r.user_id, email: r.email, name: r.name },
      at: r.created_at.toISOString(),
    })),
    rows[0]?.total ?? 0,
    paging,
  );
}

// GET /api/admin/library/summary
export async function librarySummary() {
  const [docs, scans] = await Promise.all([
    query(
      `SELECT count(*)::int AS total,
              count(*) FILTER (WHERE kind = 'pdf')::int AS pdf,
              count(*) FILTER (WHERE kind = 'image')::int AS image,
              count(*) FILTER (WHERE kind = 'note')::int AS note,
              count(*) FILTER (WHERE kind = 'link')::int AS link,
              count(*) FILTER (WHERE content <> '')::int AS "withText",
              count(DISTINCT user_id)::int AS owners,
              count(*) FILTER (WHERE created_at >= now() - interval '7 days')::int AS "newWeek"
         FROM library_docs`,
    ),
    query('SELECT count(*)::int AS pages, COALESCE(sum(octet_length(data)), 0)::bigint AS bytes FROM doc_scans'),
  ]);
  return { ...docs.rows[0], scanPages: scans.rows[0].pages, scanBytes: Number(scans.rows[0].bytes) };
}

async function loadDoc(db, req, lock = false) {
  const { rows } = await db.query(
    `SELECT d.*, u.email, u.name FROM library_docs d JOIN users u ON u.id = d.user_id
      WHERE d.user_id = $1 AND d.id = $2 ${lock ? 'FOR UPDATE OF d' : ''}`,
    [uuidParam(req.params.userId), docId(req.params.id)],
  );
  if (!rows[0]) throw notFound('No such library item.');
  return rows[0];
}

const EXCERPT = 6000;

// GET /api/admin/library/:userId/:id — the item, the start of its stored text and its scanned pages.
export async function getLibraryDoc(req) {
  const d = await loadDoc({ query }, req);
  const scans = await query(
    'SELECT page, content_type, octet_length(data)::int AS bytes, created_at FROM doc_scans WHERE user_id = $1 AND doc_id = $2 ORDER BY page',
    [d.user_id, d.id],
  );
  return {
    item: {
      ownerId: d.user_id,
      id: d.id,
      title: d.title,
      subject: d.subject,
      kind: d.kind,
      pages: d.pages,
      summary: d.summary,
      topics: Array.isArray(d.topics) ? d.topics.filter((t) => typeof t === 'string') : [],
      chars: d.content.length,
      excerpt: d.content.slice(0, EXCERPT),
      owner: { id: d.user_id, email: d.email, name: d.name },
      at: d.created_at.toISOString(),
      scans: scans.rows.map((s) => ({ page: s.page, contentType: s.content_type, bytes: s.bytes, at: s.created_at.toISOString() })),
    },
  };
}

// GET /api/admin/library/:userId/:id/scans/:page — one scanned page (image bytes).
export async function getLibraryScan(req) {
  const page = intField(req.params.page, 'Page', { min: 1, max: 20 });
  const { rows } = await query('SELECT content_type, data FROM doc_scans WHERE user_id = $1 AND doc_id = $2 AND page = $3', [
    uuidParam(req.params.userId),
    docId(req.params.id),
    page,
  ]);
  if (!rows[0]) throw notFound('No such page.');
  return new Response(rows[0].data, {
    headers: {
      'Content-Type': rows[0].content_type,
      'Content-Disposition': `inline; filename="page-${page}.${rows[0].content_type === 'image/png' ? 'png' : 'jpg'}"`,
      'Cache-Control': 'private, no-store',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}

// DELETE /api/admin/library/:userId/:id — { reason? }. Removes the item and its scanned pages from the account.
export async function deleteLibraryDoc(req) {
  const reason = typeof req.body?.reason === 'string' ? req.body.reason.trim() : '';
  if (reason.length > 300) throw badRequest('Reason is too long (300 characters max).', 'invalid_field');
  await tx(async (db) => {
    const d = await loadDoc(db, req, true);
    await db.query('DELETE FROM library_docs WHERE user_id = $1 AND id = $2', [d.user_id, d.id]); // doc_scans cascade
    await audit(req, 'doc.delete', { type: 'user', id: d.user_id, label: d.email, details: { title: d.title, kind: d.kind, id: d.id, reason } }, db);
  });
  return { ok: true };
}
