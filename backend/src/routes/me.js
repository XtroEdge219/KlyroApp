import express, { Router } from 'express';
import { AVATAR_MAX_BYTES, findVisibleAvatar, removeAvatar, saveAvatar } from '../avatars.js';
import { query } from '../db.js';
import { badRequest, cleanPassword, notFound, unauthorized } from '../http.js';
import { RESOURCES } from '../resources.js';
import {
  hashPassword,
  listSessions,
  revokeAllRefreshTokens,
  revokeSession,
  verifyPassword,
} from '../security.js';
import { findById, publicUser, updateProfile } from '../users.js';
import { listAll } from './resources.js';
import { listAssignments, listEnrollments, listExamSubmissions } from './classroom.js';
import { getView } from '../subscriptions.js';
import { cancelStripeForUser } from '../stripeBilling.js';

export const meRouter = Router();

// GET /api/me
meRouter.get('/me', async (req, res) => {
  const user = await findById(req.userId);
  if (!user) throw unauthorized('Your account no longer exists.');
  res.json({ user: publicUser(user) });
});

// PATCH /api/me — partial profile / settings update.
meRouter.patch('/me', async (req, res) => {
  const user = await updateProfile(req.userId, req.body ?? {}, req.user.role);
  if (!user) throw unauthorized('Your account no longer exists.');
  res.json({ user: publicUser(user) });
});

// PUT /api/me/avatar — body is the raw image (PNG / JPEG / WebP, 1 MB max).
meRouter.put(
  '/me/avatar',
  express.raw({ type: () => true, limit: AVATAR_MAX_BYTES }),
  async (req, res) => {
    const at = await saveAvatar(req.userId, req.body);
    res.json({ avatarUpdatedAt: at.toISOString() });
  },
);

// DELETE /api/me/avatar
meRouter.delete('/me/avatar', async (req, res) => {
  await removeAvatar(req.userId);
  res.json({ ok: true });
});

// GET /api/avatars/:userId — own picture, or that of someone you share a class with.
meRouter.get('/avatars/:userId', async (req, res) => {
  if (!/^[0-9a-f-]{36}$/i.test(req.params.userId)) throw notFound();
  const a = await findVisibleAvatar(req.params.userId, req.userId);
  if (!a) throw notFound('No picture.');
  res
    .set('Content-Type', a.content_type)
    .set('Cache-Control', 'private, no-cache')
    .set('X-Content-Type-Options', 'nosniff')
    .send(a.data);
});

// POST /api/me/password
meRouter.post('/me/password', async (req, res) => {
  const user = await findById(req.userId);
  if (!user) throw notFound();
  if (!user.password_hash) {
    throw badRequest(
      'This account signs in with Google, so it has no password yet. Use “Forgot password” on the sign-in screen to add one.',
      'no_password',
    );
  }
  if (!(await verifyPassword(String(req.body.currentPassword ?? ''), user.password_hash))) {
    throw unauthorized('Your current password is incorrect.', 'invalid_credentials');
  }
  const next = cleanPassword(req.body.newPassword, 'New password');
  await query('UPDATE users SET password_hash = $2, updated_at = now() WHERE id = $1', [
    user.id,
    await hashPassword(next),
  ]);
  // Other devices are signed out; this one stays signed in.
  await revokeAllRefreshTokens(user.id, req.sessionId);
  res.json({ ok: true });
});

// GET /api/me/sessions — devices currently signed in to this account.
meRouter.get('/me/sessions', async (req, res) => {
  const rows = await listSessions(req.userId);
  res.json({
    items: rows.map((r) => ({
      id: r.session_id,
      device: describeDevice(r.user_agent),
      createdAt: r.created_at.toISOString(),
      lastUsedAt: r.last_used_at.toISOString(),
      current: r.session_id === req.sessionId,
    })),
  });
});

// POST /api/me/sessions/revoke-others — "sign out everywhere else".
meRouter.post('/me/sessions/revoke-others', async (req, res) => {
  await revokeAllRefreshTokens(req.userId, req.sessionId);
  res.json({ ok: true });
});

// DELETE /api/me/sessions/:id — sign one device out (own sessions only).
meRouter.delete('/me/sessions/:id', async (req, res) => {
  if (!/^[0-9a-f-]{36}$/i.test(req.params.id)) throw notFound();
  const { rowCount } = await revokeSession(req.userId, req.params.id);
  if (!rowCount) throw notFound();
  res.json({ ok: true });
});

/** Short human label from a User-Agent string. */
export function describeDevice(ua = '') {
  if (!ua) return 'Unknown device';
  const os =
    /Android/i.test(ua) ? 'Android'
    : /iPhone|iPad|iOS/i.test(ua) ? 'iOS'
    : /Windows/i.test(ua) ? 'Windows'
    : /Mac OS|Macintosh/i.test(ua) ? 'macOS'
    : /Linux/i.test(ua) ? 'Linux'
    : '';
  const app =
    /Dart/i.test(ua) ? 'StudyBuddy app'
    : /Edg\//i.test(ua) ? 'Edge'
    : /Chrome/i.test(ua) ? 'Chrome'
    : /Firefox/i.test(ua) ? 'Firefox'
    : /Safari/i.test(ua) ? 'Safari'
    : 'Browser';
  return os ? `${app} on ${os}` : app;
}

// DELETE /api/me — removes the account and everything it owns.
meRouter.delete('/me', async (req, res) => {
  const user = await findById(req.userId);
  if (!user) throw notFound();
  if (user.password_hash) {
    if (!req.body?.password) throw badRequest('Enter your password to delete the account.', 'invalid_field');
    if (!(await verifyPassword(String(req.body.password), user.password_hash))) {
      throw unauthorized('Incorrect password.', 'invalid_credentials');
    }
  } else if (String(req.body?.confirmEmail ?? '').trim().toLowerCase() !== user.email.toLowerCase()) {
    // Google-only accounts have no password: typing the account email is the confirmation.
    throw badRequest('Type your account email to delete the account.', 'invalid_field');
  }
  await cancelStripeForUser(user.id); // stop card billing before the row that links it is gone
  await query('DELETE FROM users WHERE id = $1', [user.id]); // cascades to all data
  res.json({ ok: true });
});

// GET /api/bootstrap — everything the app needs right after sign-in, in one call.
meRouter.get('/bootstrap', async (req, res) => {
  const user = await findById(req.userId);
  if (!user) throw unauthorized('Your account no longer exists.');
  const names = Object.keys(RESOURCES);
  // Teachers have no student-side data and vice versa; skip collections the role can't use.
  const visible = names.filter((n) => !RESOURCES[n].roles || RESOURCES[n].roles.includes(user.role));
  const lists = await Promise.all(visible.map((n) => listAll(RESOURCES[n], req.userId)));
  const enrollments = user.role === 'student' ? await listEnrollments(req.userId) : [];
  const assignments = user.role === 'student' ? await listAssignments(req.userId) : [];
  const examSubmissions = user.role === 'teacher' ? await listExamSubmissions(req.userId) : [];
  const subscription = await getView(user.id, user.email);
  res.json({
    user: publicUser(user),
    ...Object.fromEntries(names.map((n) => [n, []])),
    ...Object.fromEntries(visible.map((n, i) => [n, lists[i]])),
    enrollments,
    assignments,
    examSubmissions,
    subscription,
  });
});
