import defaults from './plans.json' with { type: 'json' };
import { query } from './db.js';

// The plan catalogue. `plans.json` holds the built-in defaults (and ships inside the app build);
// the admin panel may override them. Overrides live in `app_settings` (key 'plans') as one full
// document and are applied in place, so every importer keeps seeing the current plans through the
// live bindings below. ensurePlans() (called per request) keeps every instance current.

export const DEFAULT_CATALOG = JSON.parse(JSON.stringify(defaults));

/** Plans that ship as defaults (they have numbers to "reset" to). Only Free is protected; the rest can be renamed, disabled or deleted. */
export const BUILT_IN_IDS = Object.keys(DEFAULT_CATALOG.plans);
export const LIMIT_KEYS = Object.keys(DEFAULT_CATALOG.plans.free.limits);

export let TRIAL_DAYS = DEFAULT_CATALOG.trialDays;
export let TRIAL_PLAN = DEFAULT_CATALOG.trialPlan;
/** A trial plan of 'free' means the trial is switched off: no one can start one and running ones give Free limits. */
export const trialOffered = () => TRIAL_PLAN !== 'free';
export let PLANS = {};
export let PLAN_IDS = [];
/** Every plan except Free, archived ones included (their subscribers still resolve). */
export let PAID_PLAN_IDS = [];

const clone = (v) => JSON.parse(JSON.stringify(v));

function normalizePlan(id, p) {
  return {
    ...p,
    description: typeof p.description === 'string' ? p.description : '',
    features: Array.isArray(p.features) ? p.features.filter((f) => typeof f === 'string' && f.trim()) : [],
    active: p.active !== false,
    productId: p.productId ?? null,
    productIdYearly: p.productIdYearly ?? null,
  };
}

/** Installs [doc] as the live catalogue (plans sorted by rank). */
export function setCatalog(doc) {
  const entries = Object.entries(doc.plans)
    .map(([id, p]) => [id, normalizePlan(id, p)])
    .sort((a, b) => a[1].rank - b[1].rank);
  PLANS = Object.fromEntries(entries);
  PLAN_IDS = entries.map(([id]) => id);
  PAID_PLAN_IDS = PLAN_IDS.filter((id) => id !== 'free');
  TRIAL_DAYS = doc.trialDays;
  TRIAL_PLAN = doc.trialPlan;
}

/** The current catalogue as a plain document (what is stored and what the panel edits). */
export const catalogDocument = () => ({
  version: DEFAULT_CATALOG.version,
  trialDays: TRIAL_DAYS,
  trialPlan: TRIAL_PLAN,
  subscriptionGroup: DEFAULT_CATALOG.subscriptionGroup,
  plans: clone(PLANS),
});

setCatalog(DEFAULT_CATALOG);

// A stored document must still hold Free and a known trial plan ('free' = no trial); anything else falls back to defaults.
function usable(doc) {
  const plans = doc?.plans;
  return plans && typeof plans === 'object' && plans.free?.limits && Number.isInteger(doc.trialDays) && plans[doc.trialPlan];
}

let loadedAt = null; // updated_at of the stored document in use

/** Reads the stored catalogue (if any) and makes it live. Returns who last changed it. */
export async function loadPlans() {
  const { rows } = await query("SELECT value, updated_at, updated_by FROM app_settings WHERE key = 'plans'");
  if (!rows[0]) {
    if (loadedAt) setCatalog(DEFAULT_CATALOG); // the override was removed elsewhere
    loadedAt = null;
    return { updatedAt: null, updatedBy: '' };
  }
  if (!usable(rows[0].value)) {
    console.error('[plans] stored catalogue is unusable; using the built-in plans');
    setCatalog(DEFAULT_CATALOG);
    return { updatedAt: null, updatedBy: '' };
  }
  const at = rows[0].updated_at.getTime();
  if (loadedAt !== at) {
    setCatalog(rows[0].value);
    loadedAt = at;
  }
  return { updatedAt: rows[0].updated_at, updatedBy: rows[0].updated_by };
}

/** Writes [doc] (inside the caller's transaction); call adoptCatalog() once it has committed. */
export async function writePlans(doc, adminEmail, db = { query }) {
  const { rows } = await db.query(
    `INSERT INTO app_settings (key, value, updated_at, updated_by) VALUES ('plans', $1::jsonb, now(), $2)
     ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now(), updated_by = EXCLUDED.updated_by
     RETURNING updated_at`,
    [JSON.stringify(doc), adminEmail ?? ''],
  );
  return rows[0].updated_at;
}

/** Makes a stored catalogue live here. Other instances pick it up within the sync interval. */
export function adoptCatalog(doc, updatedAt) {
  setCatalog(doc);
  loadedAt = updatedAt.getTime();
}

/** The stored catalogue document (or the defaults), read fresh from the database. */
export async function readCatalog(db = { query }) {
  const { rows } = await db.query("SELECT value, updated_at, updated_by FROM app_settings WHERE key = 'plans'");
  const stored = rows[0] && usable(rows[0].value) ? rows[0] : null;
  return {
    doc: clone(stored ? stored.value : DEFAULT_CATALOG),
    updatedAt: stored?.updated_at ?? null,
    updatedBy: stored?.updated_by ?? '',
  };
}

let checkedAt = 0;
let checking = null;

/**
 * Makes sure this instance has a recent copy of the stored catalogue: reads it at most once per
 * [everyMs]. Called per request (see lib/route.js); instances share no memory, so this is how an
 * admin's plan change reaches the others. Falls back to what is already live if the read fails.
 */
export function ensurePlans(everyMs = 20_000) {
  if (Date.now() - checkedAt < everyMs) return Promise.resolve();
  checking ??= loadPlans()
    .catch((e) => console.warn('[plans] using the last known catalogue:', e.message))
    .finally(() => {
      checkedAt = Date.now();
      checking = null;
    });
  return checking;
}

/** Forgets when the catalogue was last read, so the next ensurePlans() reloads it (tests). */
export const expirePlans = () => {
  checkedAt = 0;
};

export const limitsFor = (plan) => PLANS[plan]?.limits ?? PLANS.free.limits;

/** Maps an App Store product id to our plan id, or null when it isn't one of ours. */
export function planForProduct(productId) {
  if (!productId) return null;
  return (
    PAID_PLAN_IDS.find((p) => PLANS[p].productId === productId || PLANS[p].productIdYearly === productId) ?? null
  );
}

/** 'monthly' or 'yearly' for one of our product ids, null otherwise. */
export function billingForProduct(productId) {
  const plan = planForProduct(productId);
  if (!plan) return null;
  return PLANS[plan].productIdYearly === productId ? 'yearly' : 'monthly';
}

/** List price in USD per month for a product id (yearly products are spread over 12 months). */
export function monthlyUsdForProduct(productId) {
  const plan = planForProduct(productId);
  if (!plan) return 0;
  return billingForProduct(productId) === 'yearly' ? PLANS[plan].priceUsdYearly / 12 : PLANS[plan].priceUsdMonthly;
}

export const rankOf = (plan) => PLANS[plan]?.rank ?? 0;

/** The highest-ranked plan that is still offered. */
export const isTopPlan = (plan) => {
  const top = PAID_PLAN_IDS.filter((id) => PLANS[id].active).at(-1);
  return plan === top;
};

/** Paid plans an admin may put someone on or the app may sell: not archived. */
export const assignablePlanIds = () => PAID_PLAN_IDS.filter((id) => PLANS[id].active);

/** "Starter or Pro", "Starter, Pro or Gold" — for messages. */
export function planNames(ids = assignablePlanIds()) {
  const names = ids.map((id) => PLANS[id].name);
  return names.length < 2 ? (names[0] ?? '') : `${names.slice(0, -1).join(', ')} or ${names.at(-1)}`;
}

/**
 * What the client needs to render the plan catalogue, in rank order. Disabled plans are included
 * with active: false so people who still hold one can see its name and limits; the app must not sell them.
 * Deleted plans are simply absent.
 */
export function publicCatalog() {
  return {
    trialDays: TRIAL_DAYS,
    trialPlan: TRIAL_PLAN,
    plans: Object.fromEntries(
      PLAN_IDS.map((id) => [
        id,
        {
          name: PLANS[id].name,
          description: PLANS[id].description,
          features: PLANS[id].features,
          active: PLANS[id].active,
          rank: PLANS[id].rank,
          priceUsdMonthly: PLANS[id].priceUsdMonthly,
          priceUsdYearly: PLANS[id].priceUsdYearly,
          productId: PLANS[id].productId,
          productIdYearly: PLANS[id].productIdYearly,
          limits: PLANS[id].limits,
        },
      ]),
    ),
  };
}
