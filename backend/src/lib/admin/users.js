import { query, tx } from '../db.js';
import { badRequest, cleanEmail, HttpError, notFound } from '../http.js';
import { exposeDevCodes, sendCodeEmail, sendInviteEmail } from '../mailer.js';
import { describeDevice } from '../devices.js';
import { createOtp, revokeAllRefreshTokens, revokeSession } from '../security.js';
import { cancelStripeForUser } from '../stripeBilling.js';
import { getView } from '../subscriptions.js';
import {
  containsPattern,
  csvCell,
  csvResponse,
  monthStartUtc,
  optionalText,
  pageOf,
  pageParams,
  planBuckets,
  planBucketSql,
  SIGN_IN,
  uuidParam,
} from './common.js';
import { audit } from './auth.js';
import { learningOf } from './people.js';


const SORTS = {
  created: 'u.created_at DESC',
  name: 'lower(u.name) ASC, u.created_at DESC',
  active: 'last_active_at DESC NULLS LAST',
};

const summary = (r) => ({
  id: r.id,
  email: r.email,
  name: r.name,
  role: r.role,
  emailVerified: r.email_verified,
  googleLinked: r.google,
  suspended: Boolean(r.suspended_at),
  aiBlocked: r.ai_blocked,
  plan: r.plan,
  hasAvatar: r.has_avatar,
  createdAt: r.created_at.toISOString(),
  lastActiveAt: r.last_active_at?.toISOString() ?? null,
});

const LAST_ACTIVE_SQL = `GREATEST((SELECT max(r.last_used_at) FROM refresh_tokens r WHERE r.user_id = u.id),
                     (SELECT max(a.last_seen_at) FROM user_activity a WHERE a.user_id = u.id))`;
const JOINED_DAYS = { '7d': 7, '30d': 30, '90d': 90 };
const ACTIVE_WITHIN = { today: '1 day', '7d': '7 days', '30d': '30 days' };

// WHERE clause (on users u LEFT JOIN subscriptions s) shared by the list, the export and the counts.
function userFilter(req) {
  const where = [];
  const params = [];
  const add = (sql, value) => {
    params.push(value);
    where.push(sql.replaceAll('?', `$${params.length}`));
  };
  const { q, role, plan, status, signin, joined, active, ids } = req.query;

  if (typeof q === 'string' && q.trim()) {
    params.push(containsPattern(q), q.trim().toLowerCase());
    const like = '$' + (params.length - 1);
    where.push(`(u.email ILIKE ${like} OR u.name ILIKE ${like} OR u.id::text = $${params.length})`);
  }
  if (role === 'student' || role === 'teacher') add('u.role = ?', role);
  if (planBuckets().includes(plan)) add(`${planBucketSql()} = ?`, plan);
  if (status === 'suspended') where.push('u.suspended_at IS NOT NULL');
  else if (status === 'unverified') where.push('NOT u.email_verified');
  else if (status === 'ai_blocked') where.push('u.ai_blocked');
  else if (status === 'active') where.push('u.suspended_at IS NULL AND u.email_verified');
  if (Object.hasOwn(SIGN_IN, signin)) where.push(SIGN_IN[signin]);
  if (Object.hasOwn(JOINED_DAYS, joined)) add(`u.created_at >= now() - make_interval(days => ?::int)`, JOINED_DAYS[joined]);
  if (active === 'never') where.push(`${LAST_ACTIVE_SQL} IS NULL`);
  else if (Object.hasOwn(ACTIVE_WITHIN, active)) where.push(`${LAST_ACTIVE_SQL} >= now() - interval '${ACTIVE_WITHIN[active]}'`);
  if (typeof ids === 'string' && ids) {
    const list = ids
      .split(',')
      .map((x) => x.trim().toLowerCase())
      .filter((x) => /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x))
      .slice(0, 500);
    add('u.id = ANY(?::uuid[])', list);
  }
  return { where: where.length ? `WHERE ${where.join(' AND ')}` : '', params };
}

const USER_COLUMNS = `u.id, u.email, u.name, u.role, u.email_verified, u.google_sub IS NOT NULL AS google,
            u.suspended_at, u.ai_blocked, u.created_at, u.avatar_updated_at IS NOT NULL AS has_avatar,
            ${planBucketSql()} AS plan, ${LAST_ACTIVE_SQL} AS last_active_at`;

// GET /api/admin/users?q=&role=&plan=&status=&signin=&joined=&active=&sort=&page=&pageSize=
export async function listUsers(req) {
  const { where, params } = userFilter(req);
  const paging = pageParams(req.query);
  params.push(paging.size, paging.offset);
  const { rows } = await query(
    `SELECT ${USER_COLUMNS}, count(*) OVER ()::int AS total
       FROM users u LEFT JOIN subscriptions s ON s.user_id = u.id
      ${where}
      ORDER BY ${SORTS[req.query.sort] ?? SORTS.created}
      LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return pageOf(rows.map(summary), rows[0]?.total ?? 0, paging);
}

// GET /api/admin/users/summary — headline counts for the Users page (whole user base, not the current filter).
export async function usersSummary(req) {
  const { rows } = await query(
    `SELECT count(*)::int AS total,
            count(*) FILTER (WHERE u.suspended_at IS NULL AND u.email_verified)::int AS active,
            count(*) FILTER (WHERE NOT u.email_verified)::int AS unverified,
            count(*) FILTER (WHERE u.suspended_at IS NOT NULL)::int AS suspended,
            count(*) FILTER (WHERE u.created_at >= now() - interval '7 days')::int AS "newWeek",
            count(*) FILTER (WHERE ${planBucketSql()} = 'max')::int AS max
       FROM users u LEFT JOIN subscriptions s ON s.user_id = u.id`,
  );
  const perPlan = await query(`SELECT ${planBucketSql()} AS bucket, count(*)::int AS n FROM users u LEFT JOIN subscriptions s ON s.user_id = u.id GROUP BY 1`);
  const byPlan = Object.fromEntries(planBuckets().map((id) => [id, perPlan.rows.find((x) => x.bucket === id)?.n ?? 0]));
  return { ...rows[0], byPlan };
}

const EXPORT_LIMIT = 5000;
const statusOf = (r) => (r.suspended_at ? 'Suspended' : r.email_verified ? 'Active' : 'Unverified');

// GET /api/admin/users/export?<same filters as the list>&ids=a,b — CSV download, audited.
export async function exportUsers(req) {
  const { where, params } = userFilter(req);
  const { rows } = await query(
    `SELECT ${USER_COLUMNS}
       FROM users u LEFT JOIN subscriptions s ON s.user_id = u.id
      ${where}
      ORDER BY ${SORTS[req.query.sort] ?? SORTS.created}
      LIMIT ${EXPORT_LIMIT}`,
    params,
  );
  const lines = [['id', 'name', 'email', 'role', 'plan', 'status', 'joined', 'last_active'].join(',')];
  for (const r of rows) {
    lines.push(
      [r.id, r.name, r.email, r.role, r.plan, statusOf(r), r.created_at.toISOString(), r.last_active_at?.toISOString() ?? '']
        .map(csvCell)
        .join(','),
    );
  }
  await audit(req, 'users.export', { type: 'users', label: `${rows.length} users`, details: { count: rows.length, selected: Boolean(req.query.ids) } });
  return csvResponse('studybuddy-users', lines);
}

// POST /api/admin/users/invite — { email, role }. Emails an invitation; no account exists until they sign up.
export async function inviteUser(req) {
  const email = cleanEmail(req.body.email);
  const role = req.body.role === 'teacher' ? 'teacher' : 'student';
  const { rows } = await query('SELECT 1 FROM users WHERE lower(email) = $1', [email]);
  if (rows[0]) throw new HttpError(409, 'An account with this email already exists.', 'email_taken');
  const delivered = await sendInviteEmail(email, { role, invitedBy: req.admin.email });
  await audit(req, 'user.invite', { type: 'user', label: email, details: { role, delivered } });
  return { ok: true, delivered }; // the route answers 201
}

async function loadUser(id) {
  const { rows } = await query('SELECT * FROM users WHERE id = $1', [id]);
  if (!rows[0]) throw notFound('No such user.');
  return rows[0];
}

const target = (u, details) => ({ type: 'user', id: u.id, label: u.email, details });

// GET /api/admin/users/:id — profile, activity, plan, usage and recent history.
export async function getUser(req) {
  const id = uuidParam(req.params.id);
  const user = await loadUser(id);
  const month = monthStartUtc();

  const [sessions, counts, view, usage, events, history, activity, lastCalls] = await Promise.all([
    query(
      `SELECT session_id, user_agent, created_at, last_used_at FROM refresh_tokens
        WHERE user_id = $1 AND expires_at > now() ORDER BY last_used_at DESC`,
      [id],
    ),
    query(
      `SELECT (SELECT count(*)::int FROM library_docs WHERE user_id = $1) AS docs,
              (SELECT count(*)::int FROM saved_quizzes WHERE user_id = $1) AS quizzes,
              (SELECT count(*)::int FROM quiz_attempts WHERE user_id = $1) AS attempts,
              (SELECT count(*)::int FROM flashcards WHERE user_id = $1) AS flashcards,
              (SELECT count(*)::int FROM chat_messages WHERE user_id = $1) AS chats,
              (SELECT count(*)::int FROM classes WHERE user_id = $1) AS classes,
              (SELECT count(*)::int FROM class_members WHERE student_id = $1) AS enrolled,
              (SELECT count(*)::int FROM exams WHERE user_id = $1) AS exams,
              (SELECT count(*)::int FROM exam_submissions WHERE student_id = $1) AS "examsTaken",
              (SELECT count(*)::int FROM question_sets WHERE user_id = $1) AS "questionSets",
              (SELECT count(*)::int FROM question_papers WHERE user_id = $1) AS "questionPapers",
              (SELECT count(*)::int FROM bank_questions WHERE user_id = $1) AS "bankQuestions",
              (SELECT count(*)::int FROM study_sessions WHERE user_id = $1) AS "studySessions"`,
      [id],
    ),
    getView(id, user.email),
    query(
      `SELECT count(*) FILTER (WHERE kind IN ('quiz','set') AND NOT released)::int AS quiz,
              count(*) FILTER (WHERE kind = 'set' AND NOT released)::int AS sets,
              count(*) FILTER (WHERE kind = 'chat')::int AS chat,
              count(*) FILTER (WHERE kind = 'chat_error')::int AS errors,
              COALESCE(sum(COALESCE(prompt_tokens, 0) + COALESCE(completion_tokens, 0)), 0)::bigint AS tokens
         FROM ai_usage_events WHERE user_id = $1 AND created_at >= $2`,
      [id, month],
    ),
    query(
      `SELECT id, source, type, subtype, created_at FROM subscription_events
        WHERE user_id = $1 ORDER BY created_at DESC, id DESC LIMIT 15`,
      [id],
    ),
    query(
      `SELECT id, admin_email, action, details, created_at FROM admin_audit_log
        WHERE target_type = 'user' AND target_id = $1 ORDER BY created_at DESC, id DESC LIMIT 15`,
      [id],
    ),
    query(
      `SELECT count(*) FILTER (WHERE day >= (now() AT TIME ZONE 'utc')::date - 6)::int AS week,
              count(*) FILTER (WHERE day >= (now() AT TIME ZONE 'utc')::date - 29)::int AS month,
              count(*)::int AS total, to_char(min(day), 'YYYY-MM-DD') AS first_day, max(last_seen_at) AS last_seen_at
         FROM user_activity WHERE user_id = $1`,
      [id],
    ),
    query(
      `SELECT kind, model, prompt_tokens, completion_tokens, latency_ms, error_code, created_at
         FROM ai_usage_events WHERE user_id = $1 AND kind IN ('chat','chat_error')
        ORDER BY created_at DESC, id DESC LIMIT 5`,
      [id],
    ),
  ]);

  const c = counts.rows[0];
  return {
    user: {
      id: user.id,
      email: user.email,
      name: user.name,
      role: user.role,
      emailVerified: user.email_verified,
      googleLinked: Boolean(user.google_sub),
      hasPassword: Boolean(user.password_hash),
      institution: user.institution,
      affiliation: user.affiliation,
      studyGoal: user.study_goal,
      dailyGoalMinutes: user.daily_goal_minutes ?? 0,
      subjects: user.subjects,
      hasAvatar: Boolean(user.avatar_updated_at),
      createdAt: user.created_at.toISOString(),
      suspended: Boolean(user.suspended_at),
      suspendedAt: user.suspended_at?.toISOString() ?? null,
      suspendedReason: user.suspended_reason,
      aiBlocked: user.ai_blocked,
      locked: Boolean(user.locked_until && user.locked_until > new Date()),
      failedLogins: user.failed_logins,
    },
    content: c,
    learning: await learningOf(user),
    activity: {
      daysThisWeek: activity.rows[0].week,
      daysThisMonth: activity.rows[0].month,
      daysTotal: activity.rows[0].total,
      trackedSince: activity.rows[0].first_day,
      lastSeenAt: activity.rows[0].last_seen_at?.toISOString() ?? null,
    },
    sessions: sessions.rows.map((s) => ({
      id: s.session_id,
      device: describeDevice(s.user_agent),
      createdAt: s.created_at.toISOString(),
      lastUsedAt: s.last_used_at.toISOString(),
    })),
    subscription: {
      plan: view.plan,
      status: view.status,
      source: view.source,
      expiresAt: view.subscription.expiresAt,
      autoRenew: view.subscription.autoRenew,
      environment: view.subscription.environment,
      productId: view.subscription.productId,
      pendingPlan: view.subscription.pendingPlan,
      adminGranted: view.subscription.environment === 'admin',
      trial: view.trial,
      limits: view.limits,
    },
    ai: {
      quizUsed: usage.rows[0].quiz, // quizzes and question sets share the monthly quota
      setsUsed: usage.rows[0].sets,
      quizLimit: view.limits.aiQuizzesPerMonth,
      chatCalls: usage.rows[0].chat,
      errors: usage.rows[0].errors,
      tokens: Number(usage.rows[0].tokens),
      recent: lastCalls.rows.map((r) => ({
        ok: r.kind === 'chat',
        model: r.model,
        tokens: r.prompt_tokens === null && r.completion_tokens === null ? null : (r.prompt_tokens ?? 0) + (r.completion_tokens ?? 0),
        latencyMs: r.latency_ms,
        errorCode: r.error_code,
        at: r.created_at.toISOString(),
      })),
      resetsAt: view.usage.resetsAt,
    },
    subscriptionEvents: events.rows.map((e) => ({
      id: e.id,
      source: e.source,
      type: e.type,
      subtype: e.subtype,
      at: e.created_at.toISOString(),
    })),
    history: history.rows.map((h) => ({
      id: h.id,
      admin: h.admin_email,
      action: h.action,
      details: h.details,
      at: h.created_at.toISOString(),
    })),
  };
}

// POST /api/admin/users/:id/send-reset — emails the user a password-reset code (same flow as "Forgot password").
export async function sendReset(req) {
  const user = await loadUser(uuidParam(req.params.id));
  if (!user.email_verified) throw new HttpError(409, 'This email address is not verified yet, so a reset code can’t be sent.', 'email_unverified');
  const code = await createOtp(user.id, 'reset_password');
  await sendCodeEmail(user.email, { code, purpose: 'reset_password' });
  await audit(req, 'user.send_reset', target(user));
  return { ok: true, ...(exposeDevCodes ? { devCode: code } : {}) };
}

// POST /api/admin/users/:id/suspend — { reason? }. Signs the user out everywhere.
export async function suspendUser(req) {
  const id = uuidParam(req.params.id);
  const reason = optionalText(req.body.reason, 'Reason', 300);
  await tx(async (db) => {
    const { rows } = await db.query(
      `UPDATE users SET suspended_at = now(), suspended_reason = $2, updated_at = now()
        WHERE id = $1 AND suspended_at IS NULL RETURNING id, email`,
      [id, reason],
    );
    if (!rows[0]) {
      await loadUser(id); // 404 when missing
      throw new HttpError(409, 'This account is already suspended.', 'already_suspended');
    }
    await db.query('DELETE FROM refresh_tokens WHERE user_id = $1', [id]);
    await audit(req, 'user.suspend', target(rows[0], { reason }), db);
  });
  return { ok: true };
}

// POST /api/admin/users/:id/unsuspend
export async function unsuspendUser(req) {
  const id = uuidParam(req.params.id);
  const { rows } = await query(
    `UPDATE users SET suspended_at = NULL, suspended_reason = '', updated_at = now()
      WHERE id = $1 AND suspended_at IS NOT NULL RETURNING id, email`,
    [id],
  );
  if (!rows[0]) {
    await loadUser(id);
    throw new HttpError(409, 'This account is not suspended.', 'not_suspended');
  }
  await audit(req, 'user.unsuspend', target(rows[0]));
  return { ok: true };
}

// POST /api/admin/users/:id/unlock — clears the wrong-password lock.
export async function unlockUser(req) {
  const user = await loadUser(uuidParam(req.params.id));
  await query('UPDATE users SET failed_logins = 0, locked_until = NULL WHERE id = $1', [user.id]);
  await audit(req, 'user.unlock', target(user));
  return { ok: true };
}

// POST /api/admin/users/:id/revoke-sessions — signs the user out of every device.
export async function revokeUserSessions(req) {
  const user = await loadUser(uuidParam(req.params.id));
  await revokeAllRefreshTokens(user.id);
  await audit(req, 'user.revoke_sessions', target(user));
  return { ok: true };
}

// DELETE /api/admin/users/:id/sessions/:sid — signs one device out.
export async function revokeUserSession(req) {
  const user = await loadUser(uuidParam(req.params.id));
  const { rowCount } = await revokeSession(user.id, uuidParam(req.params.sid));
  if (!rowCount) throw notFound('That session is already gone.');
  await audit(req, 'user.revoke_session', target(user, { sessionId: req.params.sid }));
  return { ok: true };
}

// DELETE /api/admin/users/:id — { confirmEmail }. Removes the account and all its data. A card subscription is
// cancelled first (like DELETE /api/me); an App Store one can only be cancelled by the user, so `appStoreRenews`
// tells the panel to say so.
export async function deleteUser(req) {
  const user = await loadUser(uuidParam(req.params.id));
  if (String(req.body?.confirmEmail ?? '').trim().toLowerCase() !== user.email.toLowerCase()) {
    throw badRequest(`That email doesn’t match. Type ${user.email} to confirm.`, 'confirm_mismatch');
  }
  const { rows } = await query(
    `SELECT provider = 'apple' AND original_transaction_id IS NOT NULL AND auto_renew
            AND status IN ('active','grace','billing_retry') AS apple_renews
       FROM subscriptions WHERE user_id = $1`,
    [user.id],
  );
  const appStoreRenews = Boolean(rows[0]?.apple_renews);
  await cancelStripeForUser(user.id); // stop card billing before the row that links it is gone
  await tx(async (db) => {
    await db.query('DELETE FROM users WHERE id = $1', [user.id]); // cascades to all data
    await audit(req, 'user.delete', target(user, { role: user.role, ...(appStoreRenews ? { appStoreRenews } : {}) }), db);
  });
  return { ok: true, appStoreRenews };
}

// ───────── Data export (access request) ─────────

// Tables keyed on user_id whose rows are the person's own content, exported as stored (minus user_id).
const EXPORT_TABLES = [
  ['libraryDocs', 'library_docs', 'created_at'],
  ['chatMessages', 'chat_messages', 'created_at'],
  ['flashcards', 'flashcards', 'created_at'],
  ['savedQuizzes', 'saved_quizzes', 'created_at'],
  ['quizAttempts', 'quiz_attempts', 'created_at'],
  ['questionSets', 'question_sets', 'created_at'],
  ['studySessions', 'study_sessions', 'created_at'],
  ['classes', 'classes', 'created_at'],
  ['lessonPlans', 'lesson_plans', 'created_at'],
  ['exams', 'exams', 'created_at'],
  ['questionPapers', 'question_papers', 'created_at'],
  ['bankQuestions', 'bank_questions', 'created_at'],
  ['notifications', 'notifications', 'created_at'],
  ['activityDays', 'user_activity', 'day'],
];

const withoutOwner = (rows) => rows.map(({ user_id: _owner, ...rest }) => rest);

// GET /api/admin/users/:id/export — everything stored for one account, as a JSON file. Audited.
// Left out on purpose: the password hash, sign-in tokens and codes, Google/Apple ids, payment-provider ids and
// the custom AI key (secrets or internal handles, not the person's data). Scanned pages are listed, not embedded.
export async function exportUserData(req) {
  const user = await loadUser(uuidParam(req.params.id));
  const id = user.id;
  const tables = await Promise.all(
    EXPORT_TABLES.map(([, table, order]) => query(`SELECT * FROM ${table} WHERE user_id = $1 ORDER BY ${order}`, [id])),
  );
  const [sub, subEvents, ai, devices, joined, submissions, scans, avatar, feedback, errors, customAi] = await Promise.all([
    query(
      `SELECT plan, status, product_id, environment, provider, trial_started_at, trial_ends_at, period_started_at,
              access_until, auto_renew, pending_plan, created_at, updated_at FROM subscriptions WHERE user_id = $1`,
      [id],
    ),
    query('SELECT source, type, subtype, amount_cents, currency, created_at FROM subscription_events WHERE user_id = $1 ORDER BY created_at', [id]),
    query(
      `SELECT kind, released, model, provider, prompt_tokens, completion_tokens, latency_ms, error_code, created_at
         FROM ai_usage_events WHERE user_id = $1 ORDER BY created_at`,
      [id],
    ),
    query('SELECT user_agent, created_at, last_used_at, expires_at FROM refresh_tokens WHERE user_id = $1 ORDER BY created_at', [id]),
    query(
      `SELECT c.name AS class_name, c.subject, t.name AS teacher_name, m.joined_at FROM class_members m
         JOIN classes c ON c.user_id = m.teacher_id AND c.id = m.class_id JOIN users t ON t.id = m.teacher_id
        WHERE m.student_id = $1 ORDER BY m.joined_at`,
      [id],
    ),
    query(
      `SELECT e.title AS exam_title, e.subject, s.answers, s.score, s.total, s.duration_seconds, s.submitted_at
         FROM exam_submissions s JOIN exams e ON e.user_id = s.teacher_id AND e.id = s.exam_id
        WHERE s.student_id = $1 ORDER BY s.submitted_at`,
      [id],
    ),
    query('SELECT doc_id, page, content_type, octet_length(data)::int AS bytes, created_at FROM doc_scans WHERE user_id = $1 ORDER BY doc_id, page', [id]),
    query('SELECT content_type, data, updated_at FROM user_avatars WHERE user_id = $1', [id]),
    query('SELECT category, message, app_version, platform, status, reply, replied_at, created_at FROM feedback WHERE user_id = $1 ORDER BY created_at', [id]),
    query('SELECT platform, app_version, message, context, created_at FROM client_errors WHERE user_id = $1 ORDER BY created_at', [id]),
    query('SELECT enabled, base_url, model, updated_at FROM user_ai_settings WHERE user_id = $1', [id]),
  ]);

  const pic = avatar.rows[0];
  const data = {
    exportedAt: new Date().toISOString(),
    note: 'Everything StudyBuddy stores for this account. Secrets (password hash, sign-in tokens, API keys) are not included.',
    account: {
      id: user.id,
      email: user.email,
      name: user.name,
      role: user.role,
      emailVerified: user.email_verified,
      signIn: { password: Boolean(user.password_hash), google: Boolean(user.google_sub), apple: Boolean(user.apple_sub) },
      affiliation: user.affiliation,
      institution: user.institution,
      subjects: user.subjects,
      studyGoal: user.study_goal,
      dailyGoalMinutes: user.daily_goal_minutes,
      settings: user.settings,
      suspendedAt: user.suspended_at,
      suspendedReason: user.suspended_reason,
      aiBlocked: user.ai_blocked,
      createdAt: user.created_at,
      updatedAt: user.updated_at,
    },
    profilePicture: pic
      ? { contentType: pic.content_type, updatedAt: pic.updated_at, dataUrl: `data:${pic.content_type};base64,${pic.data.toString('base64')}` }
      : null,
    subscription: sub.rows[0] ?? null,
    subscriptionEvents: subEvents.rows,
    devices: devices.rows,
    ...Object.fromEntries(EXPORT_TABLES.map(([key], i) => [key, withoutOwner(tables[i].rows)])),
    scannedPages: scans.rows,
    classesJoined: joined.rows,
    examSubmissions: submissions.rows,
    aiUsage: ai.rows,
    customAiModel: customAi.rows[0] ?? null,
    feedback: feedback.rows,
    appErrors: errors.rows,
  };
  const items = Object.values(data).reduce((n, v) => n + (Array.isArray(v) ? v.length : 0), 0);
  await audit(req, 'user.export_data', target(user, { items }));
  const slug = user.email.replace(/[^a-z0-9]+/gi, '-').toLowerCase();
  return new Response(JSON.stringify(data, null, 2), {
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Content-Disposition': `attachment; filename="studybuddy-data-${slug}-${new Date().toISOString().slice(0, 10)}.json"`,
      'Cache-Control': 'no-store',
    },
  });
}
