import { query, tx } from '../db.js';
import { HttpError, badRequest, notFound } from '../http.js';
import {
  BUILT_IN_IDS,
  DEFAULT_CATALOG,
  LIMIT_KEYS,
  PLANS,
  PLAN_IDS,
  TRIAL_DAYS,
  TRIAL_PLAN,
  adoptCatalog,
  loadPlans,
  monthlyUsdForProduct,
  readCatalog,
  writePlans,
} from '../plans.js';
import { audit } from './auth.js';


const adminLabel = (req) => req.admin?.email ?? '';

// ───────── Field rules ─────────

// [min, max] for numbers; booleans are flagged with 'bool'. Keys mirror plans.json.
const LIMIT_RULES = {
  aiQuizzesPerMonth: { label: 'AI quizzes per month', range: [0, 100_000] },
  aiRequestsPerDay: { label: 'AI requests per day', range: [0, 100_000] },
  maxQuestionsPerQuiz: { label: 'Questions per quiz', range: [1, 100] },
  maxFilesPerQuiz: { label: 'Files per quiz', range: [1, 50] },
  maxPdfMb: { label: 'PDF size (MB)', range: [1, 200] },
  maxImageMb: { label: 'Image size (MB)', range: [1, 100] },
  maxContextChars: { label: 'Text sent to the AI (characters)', range: [1_000, 500_000] },
  maxHardDifficulty: { label: 'Hard difficulty', bool: true },
  canRegenerate: { label: 'Regenerate a quiz', bool: true },
  maxSavedQuizzes: { label: 'Saved quizzes', range: [0, 100_000] },
  maxLibraryDocs: { label: 'Library items', range: [0, 100_000] },
  adFree: { label: 'No ads', bool: true },
  priorityAi: { label: 'Priority AI', bool: true },
};
const RESERVED_IDS = new Set(['free', 'trial', 'all', 'none', 'paid', 'new', 'options', 'trial-settings']);
const MAX_PRICE = { monthly: 1000, yearly: 10_000 };

const isBuiltIn = (id) => BUILT_IN_IDS.includes(id);

function int(value, label, [min, max]) {
  const n = typeof value === 'string' && value.trim() !== '' ? Number(value) : value;
  if (!Number.isInteger(n) || n < min || n > max) {
    throw badRequest(`${label} must be a whole number from ${min} to ${max}.`, 'invalid_field');
  }
  return n;
}

function cleanLimits(input, base) {
  if (input === undefined) return base;
  if (!input || typeof input !== 'object') throw badRequest('Limits are missing.', 'invalid_field');
  const out = { ...base };
  for (const key of LIMIT_KEYS) {
    if (input[key] === undefined) continue;
    const rule = LIMIT_RULES[key];
    if (rule.bool) {
      if (typeof input[key] !== 'boolean') throw badRequest(`${rule.label} must be on or off.`, 'invalid_field');
      out[key] = input[key];
    } else {
      out[key] = int(input[key], rule.label, rule.range);
    }
  }
  return out;
}

function cleanName(value) {
  const name = typeof value === 'string' ? value.trim().replace(/\s+/g, ' ') : '';
  if (name.length < 2 || name.length > 24 || /[\u0000-\u001f<>]/.test(name)) {
    throw badRequest('Give the plan a name of 2 to 24 characters.', 'invalid_field');
  }
  return name;
}

function cleanDescription(value) {
  const text = typeof value === 'string' ? value.trim() : '';
  if (text.length > 160) throw badRequest('The description is too long (160 characters max).', 'invalid_field');
  return text;
}

/** A list of short marketing bullets; blanks are dropped, at most 8 of up to 80 characters. */
function cleanFeatures(value) {
  if (!Array.isArray(value)) throw badRequest('Features must be a list of short lines.', 'invalid_field');
  const out = value.map((f) => (typeof f === 'string' ? f.trim().replace(/\s+/g, ' ') : null)).filter((f) => f !== '');
  if (out.some((f) => f === null || f.length > 80 || /[\u0000-\u001f<>]/.test(f))) {
    throw badRequest('Each feature is a line of up to 80 characters.', 'invalid_field');
  }
  if (out.length > 8) throw badRequest('A plan can list at most 8 features.', 'invalid_field');
  return out;
}

/** '' / null clear the id; anything else must look like a store product id. */
function cleanProductId(value, label) {
  if (value === undefined) return undefined;
  const text = typeof value === 'string' ? value.trim() : '';
  if (!text) return null;
  if (text.length < 3 || text.length > 120 || !/^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(text)) {
    throw badRequest(`${label} can only hold letters, digits, dots, dashes and underscores.`, 'invalid_field');
  }
  return text;
}

// ───────── Usage numbers ─────────

const ACTIVE_SQL = `s.status IN ('active','grace') AND s.access_until > now()`;
const LIVE_SQL = `s.plan IS NOT NULL AND ${ACTIVE_SQL}`;

/** Per plan: who is on it right now, how, and what it earns. */
async function usageByPlan() {
  const [live, pending, trial] = await Promise.all([
    query(
      `SELECT s.plan, s.product_id, s.environment, s.provider, s.auto_renew, count(*)::int AS n
         FROM subscriptions s WHERE ${LIVE_SQL}
        GROUP BY 1, 2, 3, 4, 5`,
    ),
    query(
      `SELECT s.pending_plan AS plan, count(*)::int AS n FROM subscriptions s
        WHERE s.pending_plan IS NOT NULL AND ${LIVE_SQL} GROUP BY 1`,
    ),
    query(
      `SELECT count(*)::int AS n FROM subscriptions s
        WHERE s.trial_ends_at > now() AND NOT (${LIVE_SQL})`,
    ),
  ]);

  const out = {};
  const slot = (id) =>
    (out[id] ??= { total: 0, store: 0, card: 0, admin: 0, monthly: 0, yearly: 0, renewing: 0, ending: 0, mrrUsd: 0, pendingIn: 0 });
  for (const r of live.rows) {
    const u = slot(r.plan);
    const admin = r.environment === 'admin';
    u.total += r.n;
    if (admin) u.admin += r.n;
    else if (r.provider === 'stripe') u.card += r.n;
    else u.store += r.n;
    if (r.product_id && PLANS[r.plan]) {
      if (r.product_id === PLANS[r.plan].productIdYearly) u.yearly += r.n;
      else u.monthly += r.n;
    }
    if (r.auto_renew && !admin) u.renewing += r.n;
    else if (!admin) u.ending += r.n;
    if (!admin) u.mrrUsd += r.n * (r.product_id ? monthlyUsdForProduct(r.product_id) : (PLANS[r.plan]?.priceUsdMonthly ?? 0));
  }
  for (const r of pending.rows) slot(r.plan).pendingIn += r.n;
  for (const u of Object.values(out)) u.mrrUsd = Math.round(u.mrrUsd * 100) / 100;
  return { byPlan: out, trialUsers: trial.rows[0].n };
}

const emptyUsage = () => ({ total: 0, store: 0, card: 0, admin: 0, monthly: 0, yearly: 0, renewing: 0, ending: 0, mrrUsd: 0, pendingIn: 0 });

/** Why a plan can't be deleted right now, or null when it can. */
function deleteBlock(id, usage, trialPlan = TRIAL_PLAN) {
  if (id === 'free') return 'Free is every account’s starting plan and can’t be removed.';
  if (id === trialPlan) return 'This plan is what the free trial grants. Pick another trial plan first.';
  if (usage.total || usage.pendingIn) {
    const n = usage.total + usage.pendingIn;
    return `${n} ${n === 1 ? 'person is' : 'people are'} on or switching to this plan. Archive it to stop new sign-ups, or move them to another plan first.`;
  }
  return null;
}

function summarize(id, usage, { trialUsers = 0, trialPlan = TRIAL_PLAN } = {}) {
  const p = PLANS[id];
  const u = usage ?? emptyUsage();
  const builtIn = isBuiltIn(id);
  const block = deleteBlock(id, u, trialPlan);
  return {
    id,
    name: p.name,
    description: p.description,
    features: p.features,
    rank: p.rank,
    builtIn,
    inApp: true, // the app builds its plan list from the catalogue, so every plan reaches it
    active: p.active,
    free: id === 'free',
    priceUsdMonthly: p.priceUsdMonthly,
    priceUsdYearly: p.priceUsdYearly,
    productId: p.productId,
    productIdYearly: p.productIdYearly,
    sellable: Boolean(p.productId) && p.active,
    limits: p.limits,
    isTrialPlan: id === trialPlan && id !== 'free',
    trialUsers: id === trialPlan && id !== 'free' ? trialUsers : 0,
    subscribers: u,
    canDelete: block === null,
    deleteBlockedReason: block,
  };
}

async function listView() {
  const [{ byPlan, trialUsers }, meta] = await Promise.all([usageByPlan(), loadPlans()]);
  return {
    trial: { days: TRIAL_DAYS, plan: TRIAL_PLAN },
    updatedAt: meta.updatedAt,
    updatedBy: meta.updatedBy,
    limitRules: LIMIT_RULES,
    plans: PLAN_IDS.map((id) => summarize(id, byPlan[id], { trialUsers })),
  };
}

async function detailView(id) {
  await loadPlans();
  if (!PLANS[id]) throw notFound('No such plan.');
  const [{ byPlan, trialUsers }, recent, events, stored] = await Promise.all([
    usageByPlan(),
    query(
      `SELECT u.id, u.email, u.name, s.environment, s.provider, s.auto_renew, s.access_until, s.product_id
         FROM subscriptions s JOIN users u ON u.id = s.user_id
        WHERE ${LIVE_SQL} AND s.plan = $1
        ORDER BY s.updated_at DESC LIMIT 8`,
      [id],
    ),
    query(
      `SELECT created_at, admin_email, action, details FROM admin_audit_log
        WHERE target_type = 'plan' AND target_id = $1 ORDER BY created_at DESC, id DESC LIMIT 8`,
      [id],
    ),
    readCatalog(),
  ]);
  const defaults = DEFAULT_CATALOG.plans[id] ?? null;
  const p = PLANS[id];
  return {
    ...summarize(id, byPlan[id], { trialUsers }),
    defaults: defaults && { ...defaults, description: defaults.description ?? '', features: defaults.features ?? [] },
    modified:
      Boolean(defaults) &&
      (JSON.stringify(defaults.limits) !== JSON.stringify(p.limits) ||
        defaults.priceUsdMonthly !== p.priceUsdMonthly ||
        defaults.priceUsdYearly !== p.priceUsdYearly ||
        defaults.productId !== p.productId ||
        defaults.productIdYearly !== p.productIdYearly ||
        (defaults.description ?? '') !== p.description ||
        (defaults.name ?? '') !== p.name ||
        JSON.stringify(defaults.features ?? []) !== JSON.stringify(p.features ?? [])),
    updatedAt: stored.updatedAt,
    updatedBy: stored.updatedBy,
    recentSubscribers: recent.rows.map((r) => ({
      userId: r.id,
      email: r.email,
      name: r.name,
      source: r.environment === 'admin' ? 'admin' : r.provider === 'stripe' ? 'card' : 'store',
      billing: r.product_id ? (r.product_id === p.productIdYearly ? 'yearly' : 'monthly') : null,
      autoRenew: r.auto_renew && r.environment !== 'admin',
      expiresAt: r.access_until,
    })),
    history: events.rows.map((r) => ({ at: r.created_at, by: r.admin_email, action: r.action, details: r.details })),
  };
}

const planIdParam = (value) => {
  const id = String(value);
  if (!/^[a-z][a-z0-9]{1,19}$/.test(id)) throw notFound('No such plan.');
  return id;
};

// ───────── Mutations (one at a time, so two admins can't overwrite each other) ─────────

const PLAN_LOCK = 7_314_001;

async function mutateCatalog(req, change) {
  const result = await tx(async (db) => {
    await db.query('SELECT pg_advisory_xact_lock($1)', [PLAN_LOCK]);
    const { doc } = await readCatalog(db);
    const out = await change(doc, db);
    const updatedAt = await writePlans(doc, adminLabel(req), db);
    return { doc, updatedAt, out };
  });
  adoptCatalog(result.doc, result.updatedAt);
  return result.out;
}

/** Cross-plan checks on the whole document after a change. */
function assertCatalog(doc) {
  const ranks = new Map();
  const names = new Map();
  const products = new Map();
  for (const [id, p] of Object.entries(doc.plans)) {
    const clash = (map, key, what) => {
      if (map.has(key)) throw new HttpError(409, `${what} is already used by ${doc.plans[map.get(key)].name}.`, 'duplicate');
      map.set(key, id);
    };
    clash(ranks, p.rank, `Rank ${p.rank}`);
    clash(names, p.name.toLowerCase(), `The name “${p.name}”`);
    for (const pid of [p.productId, p.productIdYearly]) if (pid) clash(products, pid, `Product id ${pid}`);
  }
  const trial = doc.plans[doc.trialPlan];
  if (!trial || trial.active === false) {
    throw badRequest('The free trial needs an active plan to grant, or Free to turn it off.', 'invalid_field');
  }
}

/** Prices and product ids must make sense together. */
function checkPricing(p) {
  if (p.priceUsdYearly > 0 !== Boolean(p.productIdYearly)) {
    throw badRequest('A yearly price and a yearly product id go together: set both, or neither.', 'invalid_field');
  }
  if (p.productIdYearly && !p.productId) {
    throw badRequest('Add the monthly product id too: yearly alone can’t be sold.', 'invalid_field');
  }
  if (p.productId && p.priceUsdMonthly < 1) {
    throw badRequest('A plan with a product id needs a monthly price of at least $1.', 'invalid_field');
  }
}

/** Subscribers billed under product ids that an edit would remove. */
async function billedUnder(db, ids) {
  const list = ids.filter(Boolean);
  if (!list.length) return 0;
  const { rows } = await db.query(
    `SELECT count(*)::int AS n FROM subscriptions
      WHERE product_id = ANY($1) AND status IN ('active','grace','billing_retry')`,
    [list],
  );
  return rows[0].n;
}

// A plan field as compared for "did it change" (stored plans may omit the optional ones).
const fieldOf = (p, k) =>
  k === 'active' ? p.active !== false : k === 'description' ? (p.description ?? '') : k === 'features' ? JSON.stringify(p.features ?? []) : (p[k] ?? null);

function applyFields(body, plan, id, { create = false } = {}) {
  const free = id === 'free';
  const next = { ...plan, limits: { ...plan.limits } };

  if (body.name !== undefined) {
    const name = cleanName(body.name);
    if (free && name !== plan.name) {
      throw new HttpError(409, 'Free is every account’s starting plan and keeps its name.', 'built_in');
    }
    next.name = name;
  }
  if (body.description !== undefined) next.description = cleanDescription(body.description);
  if (body.features !== undefined) next.features = cleanFeatures(body.features);
  if (body.limits !== undefined) next.limits = cleanLimits(body.limits, next.limits);

  if (body.rank !== undefined) {
    const rank = int(body.rank, 'Rank', [1, 99]);
    if (free && rank !== plan.rank) {
      throw new HttpError(409, 'Free always stays first in the plan order.', 'built_in');
    }
    next.rank = rank;
  }
  if (body.active !== undefined) {
    if (typeof body.active !== 'boolean') throw badRequest('Active must be on or off.', 'invalid_field');
    if (!body.active && free) {
      throw new HttpError(409, 'Free is every account’s starting plan and always stays on.', 'built_in');
    }
    next.active = body.active;
  }

  const priceTouched = ['priceUsdMonthly', 'priceUsdYearly', 'productId', 'productIdYearly'].some((k) => body[k] !== undefined);
  if (priceTouched && free) throw new HttpError(409, 'Free has no price or store product.', 'built_in');
  if (body.priceUsdMonthly !== undefined) next.priceUsdMonthly = int(body.priceUsdMonthly, 'Monthly price', [0, MAX_PRICE.monthly]);
  if (body.priceUsdYearly !== undefined) next.priceUsdYearly = int(body.priceUsdYearly, 'Yearly price', [0, MAX_PRICE.yearly]);
  const pid = cleanProductId(body.productId, 'The monthly product id');
  const pidY = cleanProductId(body.productIdYearly, 'The yearly product id');
  if (pid !== undefined) next.productId = pid;
  if (pidY !== undefined) next.productIdYearly = pidY;
  if (!free && (create || priceTouched)) checkPricing(next);
  return next;
}

// ───────── Routes ─────────

// GET /api/admin/plans — every plan with its limits, price and live subscriber numbers.
export async function listPlans(req) {
  return await listView();
}

// GET /api/admin/plans/:id — one plan in full, with who is on it and its change history.
export async function getPlan(req) {
  return await detailView(planIdParam(req.params.id));
}

// POST /api/admin/plans — create a plan. { id, name, description?, rank?, priceUsdMonthly?, priceUsdYearly?,
// productId?, productIdYearly?, limits? (missing keys copy the Starter plan), active? }
export async function createPlan(req) {
  const body = req.body ?? {};
  const id = typeof body.id === 'string' ? body.id.trim().toLowerCase() : '';
  if (!/^[a-z][a-z0-9]{1,19}$/.test(id)) {
    throw badRequest('The plan id must be 2 to 20 lowercase letters or digits, starting with a letter.', 'invalid_field');
  }
  if (RESERVED_IDS.has(id)) throw badRequest(`“${id}” is reserved. Pick another id.`, 'invalid_field');

  await mutateCatalog(req, (doc) => {
    if (doc.plans[id]) throw new HttpError(409, `A plan with the id “${id}” already exists.`, 'duplicate');
    if (Object.keys(doc.plans).length >= 12) throw badRequest('That is plenty of plans: remove one before adding another.', 'limit');
    const topRank = Math.max(...Object.values(doc.plans).map((p) => p.rank));
    const template = doc.plans.pro ?? doc.plans.free;
    const blank = {
      rank: Math.min(99, topRank + 1),
      name: '',
      description: '',
      active: true,
      priceUsdMonthly: 0,
      priceUsdYearly: 0,
      productId: null,
      productIdYearly: null,
      limits: { ...template.limits },
    };
    if (body.name === undefined) throw badRequest('Give the plan a name.', 'invalid_field');
    const plan = applyFields(body, blank, id, { create: true });
    doc.plans[id] = plan;
    assertCatalog(doc);
    return plan;
  });
  await audit(req, 'plan.create', { type: 'plan', id, label: PLANS[id].name, details: { price: PLANS[id].priceUsdMonthly, rank: PLANS[id].rank } });
  return detailView(id); // the route answers 201
}

// PUT /api/admin/plans/:id — partial update of the same fields (name, description, features, rank, active, prices,
// product ids, limits). Free keeps its name, rank and on-state and has no price; every other plan is fully editable.
export async function updatePlan(req) {
  const id = planIdParam(req.params.id);
  const body = req.body ?? {};
  let changed = [];
  await mutateCatalog(req, async (doc, db) => {
    const current = doc.plans[id];
    if (!current) throw notFound('No such plan.');
    const next = applyFields(body, current, id);
    const keys = ['name', 'description', 'features', 'rank', 'active', 'priceUsdMonthly', 'priceUsdYearly', 'productId', 'productIdYearly'];
    changed = keys.filter((k) => fieldOf(next, k) !== fieldOf(current, k));
    const limitKeys = LIMIT_KEYS.filter((k) => next.limits[k] !== current.limits[k]);
    if (limitKeys.length) changed.push(...limitKeys.map((k) => `limits.${k}`));
    if (!changed.length) return null;

    const removed = [
      current.productId && current.productId !== next.productId ? current.productId : null,
      current.productIdYearly && current.productIdYearly !== next.productIdYearly ? current.productIdYearly : null,
    ];
    const n = await billedUnder(db, removed);
    if (n) {
      throw new HttpError(
        409,
        `${n} ${n === 1 ? 'subscriber is' : 'subscribers are'} billed under the product id you are changing. Their renewals would stop matching this plan.`,
        'product_in_use',
      );
    }
    if (next.active === false && id === doc.trialPlan) {
      throw new HttpError(409, 'This plan is what the free trial grants. Pick another trial plan first.', 'plan_protected');
    }
    doc.plans[id] = next;
    assertCatalog(doc);
    return next;
  });
  if (changed.length) {
    await audit(req, 'plan.update', { type: 'plan', id, label: PLANS[id].name, details: { changed } });
  }
  return await detailView(id);
}

// POST /api/admin/plans/:id/reset — a shipped plan goes back to the numbers in the server defaults
// (and comes back if it was deleted, provided its rank and name are free).
export async function resetPlan(req) {
  const id = planIdParam(req.params.id);
  if (!isBuiltIn(id)) throw new HttpError(409, 'Only built-in plans have defaults to go back to.', 'built_in');
  await mutateCatalog(req, async (doc, db) => {
    const now = doc.plans[id] ?? { productId: null, productIdYearly: null };
    const d = DEFAULT_CATALOG.plans[id];
    const n = await billedUnder(db, [
      now.productId && now.productId !== d.productId ? now.productId : null,
      now.productIdYearly && now.productIdYearly !== d.productIdYearly ? now.productIdYearly : null,
    ]);
    if (n) throw new HttpError(409, `${n} subscribers are billed under a product id that the defaults don’t have.`, 'product_in_use');
    doc.plans[id] = { ...JSON.parse(JSON.stringify(d)), active: true, description: d.description ?? '', features: d.features ?? [] };
    assertCatalog(doc);
  });
  await audit(req, 'plan.reset', { type: 'plan', id, label: PLANS[id].name });
  return await detailView(id);
}

// DELETE /api/admin/plans/:id — removes a custom plan nobody is on.
export async function deletePlan(req) {
  const id = planIdParam(req.params.id);
  let name = '';
  await mutateCatalog(req, async (doc, db) => {
    const plan = doc.plans[id];
    if (!plan) throw notFound('No such plan.');
    name = plan.name;
    const { rows } = await db.query(
      `SELECT count(*) FILTER (WHERE s.plan = $1 AND ${ACTIVE_SQL})::int AS live,
              count(*) FILTER (WHERE s.pending_plan = $1 AND ${ACTIVE_SQL})::int AS pending
         FROM subscriptions s WHERE s.plan = $1 OR s.pending_plan = $1`,
      [id],
    );
    const block = deleteBlock(id, { total: rows[0].live, pendingIn: rows[0].pending }, doc.trialPlan);
    if (block) throw new HttpError(409, block, 'plan_protected');
    const billed = await billedUnder(db, [plan.productId, plan.productIdYearly]);
    if (billed) {
      throw new HttpError(409, `${billed} ${billed === 1 ? 'subscriber is' : 'subscribers are'} still billed under this plan’s product ids. Disable the plan instead.`, 'product_in_use');
    }
    delete doc.plans[id];
    assertCatalog(doc);
  });
  await audit(req, 'plan.delete', { type: 'plan', id, label: name });
  return { ok: true };
}

// PUT /api/admin/trial-settings — { days: 1..90, plan } what a free trial grants and for how long. plan 'free' turns the trial off.
// Optional `expect: { days, plan }` = what the admin saw when the form opened; a mismatch is 409 `stale`, so a tab left
// open for hours cannot silently write old values back over another admin's change.
export async function updateTrialSettings(req) {
  const body = req.body ?? {};
  let changed = [];
  await mutateCatalog(req, (doc) => {
    const seen = body.expect;
    if (seen && typeof seen === 'object' && (Number(seen.days) !== doc.trialDays || String(seen.plan) !== doc.trialPlan)) {
      throw new HttpError(409, 'The free trial was changed since you opened this form. Close it and open it again to see the current setting.', 'stale');
    }
    const days = body.days === undefined ? doc.trialDays : int(body.days, 'Trial length', [1, 90]);
    const plan = body.plan === undefined ? doc.trialPlan : String(body.plan);
    if (!doc.plans[plan]) throw badRequest('Pick a plan for the trial, or Free for no trial.', 'invalid_field');
    changed = [days !== doc.trialDays && 'days', plan !== doc.trialPlan && 'plan'].filter(Boolean);
    doc.trialDays = days;
    doc.trialPlan = plan;
    assertCatalog(doc);
  });
  if (changed.length) {
    await audit(req, 'plan.trial.update', { type: 'plan', id: 'trial', label: 'Free trial', details: { changed, days: TRIAL_DAYS, plan: TRIAL_PLAN } });
  }
  return await listView();
}
