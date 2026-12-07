import { get } from './api.js';
import { PLAN_LABEL } from './format.js';

// One cached copy of the plan catalogue (GET /plans), shared by every page that names, filters or offers plans.
// Pages `await ensurePlans()` before they build option lists; every plan change calls `invalidate()`.

const BASE_LABELS = { free: 'Free', trial: 'Trial', pro: 'Starter', max: 'Pro' };

// Another admin may change plans while this tab is open, so a copy older than this is fetched again on the next navigation.
const MAX_AGE_MS = 60_000;

let data = null;
let loadedAt = 0;
let pending = null;

function adopt(next) {
  data = next;
  loadedAt = Date.now();
  // PLAN_LABEL is a shared registry: badges and audit text read it without needing the store.
  for (const k of Object.keys(PLAN_LABEL)) if (!(k in BASE_LABELS)) delete PLAN_LABEL[k];
  Object.assign(PLAN_LABEL, BASE_LABELS);
  for (const p of next.plans) PLAN_LABEL[p.id] = p.name;
}

/** Loads (or reuses) the catalogue. Rejects when the API does, so a page can show its error state. */
export function loadPlans({ fresh = false } = {}) {
  if (fresh) invalidate();
  if (data && Date.now() - loadedAt < MAX_AGE_MS) return Promise.resolve(data);
  pending ??= get('/plans')
    .then((r) => {
      adopt(r);
      return r;
    })
    .finally(() => {
      pending = null;
    });
  return pending;
}

/** Like loadPlans, but never throws: a page that only needs names still renders with the built-in ones. */
export async function ensurePlans() {
  try {
    return await loadPlans();
  } catch {
    return data;
  }
}

/** Forget the cached catalogue; the next load fetches it again. Call after every plan mutation. */
export function invalidate() {
  data = null;
  loadedAt = 0;
  pending = null;
}

/** Everything the store knows, or null before the first load. */
export const plansNow = () => data;

export const planLabel = (id) => PLAN_LABEL[id] ?? id;

const FALLBACK_PAID = [
  { id: 'pro', name: 'Starter', active: true, free: false },
  { id: 'max', name: 'Pro', active: true, free: false },
];

/** Plans that cost money (everything but Free), in rank order. Starter and Pro until the catalogue has loaded. */
export const paidPlans = () => (data ? data.plans.filter((p) => !p.free) : FALLBACK_PAID);

/** Paid plans that can still be given to people. Archived ones stay visible on people who already hold them. */
export const activePaidPlans = () => paidPlans().filter((p) => p.active);

/** [{ value, label }] for a filter: [All plans, Free, Trial, ...paid]. */
export function planFilterOptions(allLabel = 'All plans') {
  return [{ value: '', label: allLabel }, { value: 'free', label: 'Free' }, { value: 'trial', label: 'Trial' }, ...paidPlans().map((p) => ({ value: p.id, label: p.name }))];
}

/** [{ value, label }] for the paid-only filters: [All paid, ...each paid plan]. */
export function paidFilterOptions() {
  const paid = paidPlans();
  return [{ value: '', label: listNames(paid.map((p) => p.name)) }, ...paid.map((p) => ({ value: p.id, label: `${p.name} only` }))];
}

/** "Starter and Pro", "Starter, Pro and Gold" */
export function listNames(names) {
  if (names.length <= 1) return names[0] ?? '';
  return `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`;
}

/** "Starter and Pro" for the current paid plans. */
export const paidNames = () => listNames(paidPlans().map((p) => p.name));
