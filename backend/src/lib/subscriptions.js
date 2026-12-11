// Subscription state: trial, Apple purchases, entitlement, and AI usage quotas.
//
// The entitlement is a pure function of the stored row and the clock, so an ended
// trial or lapsed subscription stops granting access the moment its timestamp passes,
// whether or not Apple's webhook ever reaches us.
import { createHmac } from 'node:crypto';
import { config } from './config.js';
import { query, tx } from './db.js';
import { HttpError, notFound } from './http.js';
import { billingForProduct, limitsFor, planForProduct, publicCatalog, TRIAL_DAYS, TRIAL_PLAN, trialOffered } from './plans.js';
import { stripeEnabled } from './stripe.js';

export const MANAGE_URL = 'https://apps.apple.com/account/subscriptions';
const DAY_MS = 24 * 60 * 60 * 1000;
const PAID_STATES = ['active', 'grace'];
const NIL_UUID = '00000000-0000-0000-0000-000000000000';

// ───────── Trial eligibility ─────────

/** Lower-cases, drops +tags, and collapses Gmail dots so aliases map to one person. */
export function normalizeEmail(email) {
  const [rawLocal = '', rawDomain = ''] = String(email).trim().toLowerCase().split('@');
  const domain = rawDomain === 'googlemail.com' ? 'gmail.com' : rawDomain;
  let local = rawLocal.split('+')[0];
  if (domain === 'gmail.com') local = local.replaceAll('.', '');
  return `${local}@${domain}`;
}

export const trialKey = (email) =>
  createHmac('sha256', config.jwtSecret).update(normalizeEmail(email)).digest('hex');

// ───────── Entitlement (pure) ─────────

const iso = (d) => (d ? new Date(d).toISOString() : null);
const monthStart = (now) => new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1));
const nextMonthStart = (now) => new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1));

export function hasPaidAccess(row, now = new Date()) {
  return Boolean(
    row.plan && PAID_STATES.includes(row.status) && row.access_until && new Date(row.access_until) > now,
  );
}

export function hasTrialAccess(row, now = new Date()) {
  return trialOffered() && Boolean(row.trial_ends_at && new Date(row.trial_ends_at) > now);
}

/**
 * Resolves what the user may do right now.
 * @returns {{plan: string, status: string, source: string|null}}
 */
export function resolveEntitlement(row, now = new Date()) {
  if (hasPaidAccess(row, now)) {
    return {
      plan: row.plan,
      source: row.provider === 'stripe' ? 'stripe' : 'apple',
      status: row.status === 'grace' ? 'grace' : row.auto_renew ? 'active' : 'cancelled',
    };
  }
  if (hasTrialAccess(row, now)) return { plan: TRIAL_PLAN, source: 'trial', status: 'trial' };
  let status = 'free';
  if (row.plan && row.status === 'billing_retry') status = 'billing_retry';
  else if (row.plan && row.status === 'revoked') status = 'revoked';
  else if (row.plan && row.original_transaction_id) status = 'expired';
  return { plan: 'free', source: null, status };
}

export function buildView(row, { eligible, used, now = new Date() }) {
  const ent = resolveEntitlement(row, now);
  const limits = limitsFor(ent.plan);
  const trialEnds = row.trial_ends_at ? new Date(row.trial_ends_at) : null;
  return {
    plan: ent.plan,
    status: ent.status,
    source: ent.source,
    limits,
    usage: {
      used,
      limit: limits.aiQuizzesPerMonth,
      resetsAt: nextMonthStart(now).toISOString(),
    },
    subscription: {
      plan: row.plan ?? null,
      productId: row.product_id ?? null,
      provider: row.plan ? (row.provider ?? 'apple') : null,
      billing: row.product_id ? billingForProduct(row.product_id) : null,
      autoRenew: Boolean(row.plan) && row.auto_renew,
      pendingPlan: row.pending_plan ?? null,
      periodStartedAt: iso(row.period_started_at),
      expiresAt: iso(row.access_until),
      lapsed: Boolean(row.plan) && !hasPaidAccess(row, now),
      environment: row.environment ?? null,
    },
    trial: {
      eligible,
      active: hasTrialAccess(row, now),
      startedAt: iso(row.trial_started_at),
      endsAt: iso(row.trial_ends_at),
      daysLeft: trialEnds && trialEnds > now ? Math.ceil((trialEnds - now) / DAY_MS) : 0,
      expired: Boolean(trialEnds) && trialEnds <= now,
      days: TRIAL_DAYS,
    },
    appAccountToken: row.app_account_token,
    manageUrl: MANAGE_URL,
    payments: { stripe: stripeEnabled() },
    catalog: publicCatalog(),
    serverTime: now.toISOString(),
  };
}

// ───────── Storage helpers ─────────

async function ensureRow(db, userId) {
  await db.query('INSERT INTO subscriptions (user_id) VALUES ($1) ON CONFLICT DO NOTHING', [userId]);
}

export async function lockRow(db, userId) {
  await ensureRow(db, userId);
  const { rows } = await db.query('SELECT * FROM subscriptions WHERE user_id = $1 FOR UPDATE', [userId]);
  return rows[0];
}

async function usageCount(db, userId, now) {
  const { rows } = await db.query(
    `SELECT count(*)::int AS n FROM ai_usage_events
      WHERE user_id = $1 AND kind IN ('quiz','set') AND NOT released AND created_at >= $2`,
    [userId, monthStart(now)],
  );
  return rows[0].n;
}

async function trialEligible(db, row, email) {
  if (!trialOffered() || row.trial_started_at || row.original_transaction_id || row.plan) return false;
  const { rowCount } = await db.query('SELECT 1 FROM trial_claims WHERE email_hash = $1', [trialKey(email)]);
  return rowCount === 0;
}

/** The full subscription view for one user (what the app renders and gates on). */
export async function getView(userId, email, db = { query }) {
  await ensureRow(db, userId);
  const { rows } = await db.query('SELECT * FROM subscriptions WHERE user_id = $1', [userId]);
  const row = rows[0];
  const now = new Date();
  const [used, eligible] = await Promise.all([usageCount(db, userId, now), trialEligible(db, row, email)]);
  return buildView(row, { eligible, used, now });
}

/** Just the effective plan's limits, for server-side gates. */
export async function getLimits(userId) {
  await ensureRow({ query }, userId);
  const { rows } = await query('SELECT * FROM subscriptions WHERE user_id = $1', [userId]);
  const ent = resolveEntitlement(rows[0]);
  return { plan: ent.plan, limits: limitsFor(ent.plan) };
}

export async function recordEvent(db, userId, source, key, type, subtype = null, originalTransactionId = null) {
  const { rowCount } = await db.query(
    `INSERT INTO subscription_events (user_id, source, event_key, type, subtype, original_transaction_id)
     VALUES ($1,$2,$3,$4,$5,$6) ON CONFLICT (source, event_key) DO NOTHING`,
    [userId, source, key, type, subtype, originalTransactionId],
  );
  return rowCount === 1; // false → already processed
}

// ───────── Free trial ─────────

export async function startTrial(userId, email) {
  if (!trialOffered()) throw new HttpError(409, 'There is no free trial right now.', 'trial_not_eligible');
  await tx(async (db) => {
    const row = await lockRow(db, userId);
    if (row.trial_started_at || row.plan || row.original_transaction_id) {
      throw new HttpError(409, 'The free trial is only available once.', 'trial_not_eligible');
    }
    const claim = await db.query(
      'INSERT INTO trial_claims (email_hash) VALUES ($1) ON CONFLICT DO NOTHING RETURNING 1',
      [trialKey(email)],
    );
    if (!claim.rowCount) {
      throw new HttpError(409, 'This email has already used its free trial.', 'trial_not_eligible');
    }
    const now = new Date();
    await db.query(
      'UPDATE subscriptions SET trial_started_at = $2, trial_ends_at = $3, updated_at = now() WHERE user_id = $1',
      [userId, now, new Date(now.getTime() + TRIAL_DAYS * DAY_MS)],
    );
    await recordEvent(db, userId, 'trial', `trial:${userId}`, 'TRIAL_STARTED');
  });
  return getView(userId, email);
}

/** Ends the trial immediately. The claim stays, so it cannot be started again. */
export async function cancelTrial(userId, email) {
  await tx(async (db) => {
    const row = await lockRow(db, userId);
    if (!hasTrialAccess(row)) throw new HttpError(409, 'There is no active trial to cancel.', 'no_active_trial');
    await db.query('UPDATE subscriptions SET trial_ends_at = now(), updated_at = now() WHERE user_id = $1', [userId]);
    await recordEvent(db, userId, 'trial', `trial-cancel:${userId}`, 'TRIAL_CANCELLED');
  });
  return getView(userId, email);
}

// ───────── Apple purchases ─────────

const ms = (v) => (v == null ? null : new Date(v));
const eq = (a, b) => String(a ?? '').toLowerCase() === String(b ?? '').toLowerCase();
const isUuid = (v) => typeof v === 'string' && /^[0-9a-f-]{36}$/i.test(v);

/**
 * Works out the next stored state from a verified transaction (and renewal info when we have it).
 * `notification` carries the App Store notification type/subtype when the data came from a webhook.
 */
export function deriveState(row, txn, renewal, notification, now = new Date()) {
  const plan = planForProduct(txn.productId);
  const expires = ms(txn.expiresDate);
  const next = {
    plan,
    product_id: txn.productId,
    original_transaction_id: txn.originalTransactionId,
    latest_transaction_id: txn.transactionId ?? null,
    environment: txn.environment ?? null,
    period_started_at: ms(txn.purchaseDate),
    auto_renew: row.auto_renew,
    pending_plan: row.pending_plan,
    provider: 'apple',
  };

  if (renewal) {
    next.auto_renew = renewal.autoRenewStatus === 1;
    const target = planForProduct(renewal.autoRenewProductId);
    next.pending_plan = target && target !== plan ? target : null;
  } else {
    if (row.plan !== plan) next.pending_plan = null; // an upgrade/crossgrade just took effect
    // A new live transaction we have no renewal info for is a fresh purchase or renewal,
    // which Apple starts with auto-renew on (e.g. re-subscribing after turning it off).
    if (txn.transactionId !== row.latest_transaction_id && ms(txn.expiresDate) > now && !txn.revocationDate) {
      next.auto_renew = true;
    }
  }

  const type = notification?.type;
  const grace = ms(renewal?.gracePeriodExpiresDate);

  if (txn.revocationDate || type === 'REFUND' || type === 'REVOKE') {
    return {
      ...next,
      status: 'revoked',
      access_until: ms(txn.revocationDate) ?? now,
      auto_renew: false,
      pending_plan: null,
    };
  }
  if (type === 'EXPIRED') {
    return { ...next, status: 'expired', access_until: expires, auto_renew: false, pending_plan: null };
  }
  if (type === 'GRACE_PERIOD_EXPIRED') {
    return { ...next, status: 'billing_retry', access_until: expires };
  }
  if (expires && expires > now) {
    return { ...next, status: 'active', access_until: expires };
  }
  // The period has ended and it was not renewed (yet).
  if (renewal?.isInBillingRetryPeriod || type === 'DID_FAIL_TO_RENEW') {
    if (grace && grace > now) return { ...next, status: 'grace', access_until: grace };
    return { ...next, status: 'billing_retry', access_until: expires };
  }
  return { ...next, status: 'expired', access_until: expires, auto_renew: false, pending_plan: null };
}

export async function writeState(db, userId, state, signedAt) {
  await db.query(
    `UPDATE subscriptions SET plan=$2, status=$3, product_id=$4, original_transaction_id=$5,
       latest_transaction_id=$6, environment=$7, period_started_at=$8, access_until=$9,
       auto_renew=$10, pending_plan=$11, last_signed_at=GREATEST(last_signed_at, $12), provider=$13, updated_at=now()
     WHERE user_id=$1`,
    [
      userId,
      state.plan,
      state.status,
      state.product_id,
      state.original_transaction_id,
      state.latest_transaction_id,
      state.environment,
      state.period_started_at,
      state.access_until,
      state.auto_renew,
      state.pending_plan,
      signedAt,
      state.provider ?? 'apple',
    ],
  );
}

function checkTransaction(txn) {
  if (!txn?.originalTransactionId || !planForProduct(txn.productId)) {
    throw new HttpError(400, 'That product is not part of StudyBuddy.', 'unknown_product');
  }
  if (txn.type && txn.type !== 'Auto-Renewable Subscription') {
    throw new HttpError(400, 'That purchase is not a subscription.', 'unknown_product');
  }
}

/** Makes sure a transaction belongs to this account before it can grant anything. */
async function assertOwnership(db, userId, row, txn) {
  const anotherAccount = (message) =>
    new HttpError(409, message, 'purchase_belongs_to_another_account');
  const bound = await db.query(
    'SELECT 1 FROM subscriptions WHERE original_transaction_id = $1 AND user_id <> $2',
    [txn.originalTransactionId, userId],
  );
  if (bound.rowCount) {
    throw anotherAccount('This subscription is already linked to another StudyBuddy account.');
  }
  if (isUuid(txn.appAccountToken) && !eq(txn.appAccountToken, row.app_account_token)) {
    const owner = await db.query(
      'SELECT 1 FROM subscriptions WHERE app_account_token = $1 AND user_id <> $2',
      [txn.appAccountToken.toLowerCase(), userId],
    );
    if (owner.rowCount) {
      throw anotherAccount('This purchase was made from a different StudyBuddy account.');
    }
    // Otherwise the account that bought it was deleted; the Apple ID owner may reclaim it.
  }
}

/**
 * Applies transactions the device reported (purchase, renewal seen on launch, or restore).
 * Older transactions never overwrite a newer period.
 */
export async function applyClientTransactions(userId, email, transactions, renewals = []) {
  const ordered = [...transactions].sort((a, b) => (a.expiresDate ?? 0) - (b.expiresDate ?? 0));
  await tx(async (db) => {
    let row = await lockRow(db, userId);
    for (const txn of ordered) {
      checkTransaction(txn);
      await assertOwnership(db, userId, row, txn);
      const renewal = renewals.find((r) => r.originalTransactionId === txn.originalTransactionId) ?? null;
      await recordEvent(
        db, userId, 'client', `${txn.transactionId}:${txn.revocationDate ?? ''}`,
        'CLIENT_TRANSACTION', null, txn.originalTransactionId,
      );

      const sameChain = row.original_transaction_id === txn.originalTransactionId;
      const incoming = ms(txn.expiresDate);
      const current = row.access_until ? new Date(row.access_until) : null;
      const isRevocation = Boolean(txn.revocationDate);
      // Ignore a report older than what we already know about this chain.
      if (sameChain && !isRevocation && current && incoming && incoming < current) continue;
      // A different Apple subscription chain only replaces ours if it runs longer.
      if (!sameChain && row.original_transaction_id && current && incoming && incoming < current) continue;
      if (sameChain && isRevocation && row.status === 'revoked') continue;

      await writeState(db, userId, deriveState(row, txn, renewal, null), ms(txn.signedDate) ?? new Date());
      row = await lockRow(db, userId);
    }
  });
  return getView(userId, email);
}

// ───────── App Store Server Notifications V2 ─────────

/** @returns {Promise<{handled: boolean, reason?: string}>} */
export async function applyNotification(decoded, txn, renewal) {
  const type = decoded.notificationType;
  const subtype = decoded.subtype;
  const key = decoded.notificationUUID;
  if (!key) throw new HttpError(400, 'Malformed notification.', 'invalid_receipt');

  return tx(async (db) => {
    const fresh = await recordEvent(
      db, null, 'apple_notification', key, type ?? 'UNKNOWN', subtype ?? null, txn?.originalTransactionId ?? null,
    );
    if (!fresh) return { handled: false, reason: 'duplicate' };
    if (!txn) return { handled: false, reason: 'no_transaction' };
    if (!planForProduct(txn.productId)) return { handled: false, reason: 'unknown_product' };

    const token = isUuid(txn.appAccountToken) ? txn.appAccountToken.toLowerCase() : NIL_UUID;
    const found = await db.query(
      `SELECT user_id FROM subscriptions WHERE original_transaction_id = $1
       UNION SELECT user_id FROM subscriptions WHERE app_account_token = $2::uuid`,
      [txn.originalTransactionId, token],
    );
    const userId = found.rows[0]?.user_id;
    // Not linked to an account yet: the device reports the purchase on its next launch.
    if (!userId) return { handled: false, reason: 'unknown_user' };
    await db.query(
      'UPDATE subscription_events SET user_id = $2 WHERE source = $3 AND event_key = $1',
      [key, userId, 'apple_notification'],
    );

    const row = await lockRow(db, userId);
    // An old Apple chain must not overwrite what Stripe currently bills.
    if (row.provider === 'stripe' && row.original_transaction_id !== txn.originalTransactionId) {
      return { handled: false, reason: 'other_provider' };
    }
    const signedAt = ms(decoded.signedDate) ?? new Date();
    if (new Date(row.last_signed_at) > signedAt) return { handled: false, reason: 'stale' };
    await writeState(db, userId, deriveState(row, txn, renewal, { type, subtype }), signedAt);
    return { handled: true };
  });
}

// ───────── AI usage quota ─────────

const planLimit = (message) => new HttpError(402, message, 'plan_limit');

/**
 * Checks the request against the user's plan and, if allowed, reserves one generation.
 * The AI call itself runs on the device, so this is where the quota is enforced.
 */
export async function reserveGeneration(userId, request) {
  const { questionCount, difficulty, files, regenerate = false, kind = 'quiz' } = request;
  // A question set (MCQ + short + long, sized by the material) or a teacher's AI questions
  // from a topic counts as one generation like a quiz, but its length follows the content,
  // so the per-quiz question cap does not apply. Topic-based sets carry no files.
  const isSet = kind === 'set';
  return tx(async (db) => {
    const blocked = await db.query('SELECT ai_blocked FROM users WHERE id = $1', [userId]);
    if (blocked.rows[0]?.ai_blocked) {
      throw new HttpError(403, 'AI features are turned off for your account. Contact support.', 'ai_blocked');
    }
    const row = await lockRow(db, userId);
    const now = new Date();
    const ent = resolveEntitlement(row, now);
    const limits = limitsFor(ent.plan);

    if (!Number.isInteger(questionCount) || questionCount < 1) {
      throw new HttpError(400, 'Choose how many questions you want.', 'invalid_field');
    }
    // Regenerating reuses the text of an earlier quiz, so it carries no files.
    const list = regenerate === true ? (files ?? []) : files;
    if (
      !Array.isArray(list) ||
      (regenerate !== true && !isSet && !list.length) ||
      list.some((f) => !['pdf', 'image'].includes(f?.kind) || !(f?.bytes >= 0))
    ) {
      throw new HttpError(400, 'Add at least one file.', 'invalid_field');
    }
    if (regenerate === true && !limits.canRegenerate) {
      throw planLimit('Generating new questions from the same material is available on Starter and Pro.');
    }
    if (!isSet && questionCount > limits.maxQuestionsPerQuiz) {
      throw planLimit(`Your plan allows up to ${limits.maxQuestionsPerQuiz} questions per quiz.`);
    }
    if (difficulty === 3 && !limits.maxHardDifficulty) {
      throw planLimit('Hard difficulty is available on Starter and Pro.');
    }
    if (list.length > limits.maxFilesPerQuiz) {
      const n = limits.maxFilesPerQuiz;
      throw planLimit(`Your plan allows ${n} file${n === 1 ? '' : 's'} per quiz.`);
    }
    for (const f of list) {
      const isPdf = f.kind === 'pdf';
      const mb = isPdf ? limits.maxPdfMb : limits.maxImageMb;
      if (f.bytes > mb * 1024 * 1024) {
        throw planLimit(`Your plan allows ${isPdf ? 'PDFs' : 'images'} up to ${mb} MB.`);
      }
    }
    const used = await usageCount(db, userId, now);
    if (used >= limits.aiQuizzesPerMonth) {
      throw new HttpError(402, 'You’ve used this month’s AI quizzes on your plan.', 'quota_exceeded');
    }
    // Sets share the quiz quota but keep their own kind, so the panel can tell them apart.
    const { rows } = await db.query('INSERT INTO ai_usage_events (user_id, kind) VALUES ($1, $2) RETURNING id', [
      userId,
      isSet ? 'set' : 'quiz',
    ]);
    return {
      reservationId: rows[0].id,
      plan: ent.plan,
      used: used + 1,
      limit: limits.aiQuizzesPerMonth,
      resetsAt: nextMonthStart(now).toISOString(),
    };
  });
}

/** Gives a reserved generation back (the quiz failed to generate). */
export async function releaseGeneration(userId, reservationId) {
  if (!/^[0-9a-f-]{36}$/i.test(reservationId)) throw notFound();
  const { rowCount } = await query(
    'UPDATE ai_usage_events SET released = true WHERE id = $1 AND user_id = $2 AND NOT released',
    [reservationId, userId],
  );
  return rowCount === 1;
}

/** Throws unless the user may store one more saved quiz on their plan. */
export async function assertCanSaveQuiz(userId, quizId) {
  const existing = await query('SELECT 1 FROM saved_quizzes WHERE user_id = $1 AND id = $2', [userId, quizId]);
  if (existing.rowCount) return; // updating, not adding
  const { limits } = await getLimits(userId);
  const { rows } = await query('SELECT count(*)::int AS n FROM saved_quizzes WHERE user_id = $1', [userId]);
  if (rows[0].n >= limits.maxSavedQuizzes) {
    throw planLimit(`Your plan keeps up to ${limits.maxSavedQuizzes} saved quizzes. Delete one or upgrade.`);
  }
}

/** Throws unless the user may keep one more document in the library on their plan. */
export async function assertCanAddDoc(userId, docId) {
  const existing = await query('SELECT 1 FROM library_docs WHERE user_id = $1 AND id = $2', [userId, docId]);
  if (existing.rowCount) return; // updating, not adding
  const { limits } = await getLimits(userId);
  const { rows } = await query('SELECT count(*)::int AS n FROM library_docs WHERE user_id = $1', [userId]);
  if (rows[0].n >= limits.maxLibraryDocs) {
    throw planLimit(`Your plan keeps up to ${limits.maxLibraryDocs} items in your library. Delete one or upgrade.`);
  }
}
