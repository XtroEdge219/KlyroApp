import { query } from './db.js';
import { badRequest, HttpError } from './http.js';

export const AVATAR_MAX_BYTES = 1024 * 1024;

/** Identifies the format from the file's own bytes; the client's Content-Type is not trusted. */
export function sniffImage(buf) {
  if (buf.length >= 8 && buf.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) {
    return 'image/png';
  }
  if (buf.length >= 3 && buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) return 'image/jpeg';
  if (buf.length >= 12 && buf.toString('ascii', 0, 4) === 'RIFF' && buf.toString('ascii', 8, 12) === 'WEBP') {
    return 'image/webp';
  }
  return null;
}

export async function saveAvatar(userId, buf) {
  if (!Buffer.isBuffer(buf) || buf.length === 0) throw badRequest('Send the image as the request body.', 'invalid_image');
  if (buf.length > AVATAR_MAX_BYTES) throw new HttpError(413, 'That picture is too large (1 MB max).', 'too_large');
  const type = sniffImage(buf);
  if (!type) throw badRequest('Use a PNG, JPEG or WebP picture.', 'invalid_image');
  await query(
    `INSERT INTO user_avatars (user_id, content_type, data) VALUES ($1, $2, $3)
     ON CONFLICT (user_id) DO UPDATE SET content_type = $2, data = $3, updated_at = now()`,
    [userId, type, buf],
  );
  const { rows } = await query('UPDATE users SET avatar_updated_at = now() WHERE id = $1 RETURNING avatar_updated_at', [userId]);
  return rows[0]?.avatar_updated_at ?? null;
}

export async function removeAvatar(userId) {
  await query('DELETE FROM user_avatars WHERE user_id = $1', [userId]);
  await query('UPDATE users SET avatar_updated_at = NULL WHERE id = $1', [userId]);
}

/**
 * The image as an HTTP response. `private, no-cache` lets the browser keep a copy but forces it to
 * revalidate, and the ETag (the picture's version) turns an unchanged picture into a 304.
 */
export function avatarResponse(req, a) {
  const etag = `"${new Date(a.updated_at).getTime().toString(36)}"`;
  const headers = {
    'Cache-Control': 'private, no-cache',
    ETag: etag,
    Vary: 'Authorization',
    'X-Content-Type-Options': 'nosniff',
  };
  if (req.headers.get('if-none-match') === etag) return new Response(null, { status: 304, headers });
  return new Response(a.data, { headers: { ...headers, 'Content-Type': a.content_type } });
}

/**
 * A picture is visible to its owner and to people they share a class with
 * (a teacher and the students enrolled with them). Anyone else gets nothing.
 */
export async function findVisibleAvatar(ownerId, viewerId) {
  const { rows } = await query(
    `SELECT a.content_type, a.data, a.updated_at FROM user_avatars a
      WHERE a.user_id = $1
        AND ($1 = $2 OR EXISTS (
              SELECT 1 FROM class_members m
               WHERE (m.teacher_id = $2 AND m.student_id = $1)
                  OR (m.student_id = $2 AND m.teacher_id = $1)))`,
    [ownerId, viewerId],
  );
  return rows[0] ?? null;
}
