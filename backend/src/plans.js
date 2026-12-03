import { readFileSync } from 'node:fs';

const catalog = JSON.parse(readFileSync(new URL('./plans.json', import.meta.url), 'utf8'));

export const TRIAL_DAYS = catalog.trialDays;
export const TRIAL_PLAN = catalog.trialPlan;
export const PLANS = catalog.plans;
export const PLAN_IDS = Object.keys(PLANS);
export const PAID_PLAN_IDS = PLAN_IDS.filter((p) => PLANS[p].productId);

export const limitsFor = (plan) => PLANS[plan]?.limits ?? PLANS.free.limits;

/** Maps an App Store product id to our plan id, or null when it isn't one of ours. */
export function planForProduct(productId) {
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

/** What the client needs to render the plan catalogue. */
export function publicCatalog() {
  return {
    trialDays: TRIAL_DAYS,
    plans: Object.fromEntries(
      PLAN_IDS.map((id) => [
        id,
        {
          name: PLANS[id].name,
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
