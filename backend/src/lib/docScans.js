import { query } from './db.js';
import { badRequest, HttpError, notFound } from './http.js';
import { sniffImage } from './avatars.js';

/** One scanned page (the app sends a JPEG of at most ~1800 px, usually well under 1 MB). */
export const SCAN_MAX_BYTES = 2 * 1024 * 1024;
export const SCAN_MAX_PAGES = 20;

function cleanPage(value) {
  const page = Number(value);
  if (!Number.isInteger(page) || page < 1 || page > SCAN_MAX_PAGES) {
    throw badRequest(`Page must be between 1 and ${SCAN_MAX_PAGES}.`, 'invalid_page');
  }
  return page;
}

async function assertDoc(userId, docId) {
  const { rowCount } = await query('SELECT 1 FROM library_docs WHERE user_id = $1 AND id = $2', [userId, docId]);
  if (!rowCount) throw notFound('That library item does not exist.');
}

export async function saveScanPage(userId, docId, pageValue, buf) {
  const page = cleanPage(pageValue);
  if (!Buffer.isBuffer(buf) || buf.length === 0) throw badRequest('Send the picture as the request body.', 'invalid_image');
  if (buf.length > SCAN_MAX_BYTES) throw new HttpError(413, 'That page is too large (2 MB max).', 'too_large');
  const type = sniffImage(buf);
  if (!type) throw badRequest('Use a PNG, JPEG or WebP picture.', 'invalid_image');
  await assertDoc(userId, docId);
  await query(
    `INSERT INTO doc_scans (user_id, doc_id, page, content_type, data) VALUES ($1, $2, $3, $4, $5)
     ON CONFLICT (user_id, doc_id, page) DO UPDATE SET content_type = $4, data = $5, created_at = now()`,
    [userId, docId, page, type, buf],
  );
  return page;
}

export async function listScanPages(userId, docId) {
  await assertDoc(userId, docId);
  const { rows } = await query(
    'SELECT page, content_type, octet_length(data) AS size FROM doc_scans WHERE user_id = $1 AND doc_id = $2 ORDER BY page',
    [userId, docId],
  );
  return rows.map((r) => ({ page: r.page, contentType: r.content_type, size: Number(r.size) }));
}

export async function findScanPage(userId, docId, pageValue) {
  const page = cleanPage(pageValue);
  const { rows } = await query(
    'SELECT content_type, data FROM doc_scans WHERE user_id = $1 AND doc_id = $2 AND page = $3',
    [userId, docId, page],
  );
  return rows[0] ?? null;
}

export async function removeScanPages(userId, docId) {
  await query('DELETE FROM doc_scans WHERE user_id = $1 AND doc_id = $2', [userId, docId]);
}
