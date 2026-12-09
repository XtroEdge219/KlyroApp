import { ApiError, post, put, del } from '../api.js';
import { badge, confirmDialog, formDialog, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtNum, fmtUsd, plural } from '../format.js';
import { activePaidPlans, invalidate, loadPlans, planLabel } from '../plansStore.js';

// Pieces shared by the Plans list and the plan page: how a limit reads, the badges, and the
// archive / reset / delete / trial actions with their confirmations.

/** The 13 limits in four groups (keys match the server's plan limits). */
export const LIMIT_GROUPS = [
  { title: 'AI', keys: ['aiQuizzesPerMonth', 'aiRequestsPerDay', 'maxContextChars'] },
  { title: 'Quizzes and files', keys: ['maxQuestionsPerQuiz', 'maxFilesPerQuiz', 'maxPdfMb', 'maxImageMb', 'maxHardDifficulty', 'canRegenerate'] },
  { title: 'Library', keys: ['maxSavedQuizzes', 'maxLibraryDocs'] },
  { title: 'Perks', keys: ['adFree', 'priorityAi'] },
];
export const LIMIT_KEYS = LIMIT_GROUPS.flatMap((g) => g.keys);

/** What a number is counted in, shown beside inputs and after values where the unit isn't obvious. */
export const LIMIT_UNIT = {
  aiQuizzesPerMonth: 'per month',
  aiRequestsPerDay: 'per day',
  maxContextChars: 'characters',
  maxQuestionsPerQuiz: 'questions',
  maxFilesPerQuiz: 'files',
  maxPdfMb: 'MB',
  maxImageMb: 'MB',
  maxSavedQuizzes: 'quizzes',
  maxLibraryDocs: 'items',
};

/** One limit as text: "50 MB", "60,000 chars", "Yes". */
export function fmtLimit(key, value) {
  if (typeof value === 'boolean') return value ? 'Yes' : 'No';
  if (key === 'maxPdfMb' || key === 'maxImageMb') return `${fmtNum(value)} MB`;
  if (key === 'maxContextChars') return `${fmtNum(value)} chars`;
  return fmtNum(value);
}

/** A limit in a comparison grid: a check or dash for on/off limits, the number otherwise. */
export function limitCell(key, value) {
  if (typeof value === 'boolean') {
    return h(
      'span',
      { class: `limit-flag ${value ? 'is-on' : 'is-off'}`, role: 'img', 'aria-label': value ? 'Included' : 'Not included' },
      icon(value ? 'check' : 'minus', 16),
    );
  }
  return h('span', { class: 'limit-num' }, fmtLimit(key, value));
}

export const monthlyText = (p) => (p.free ? 'Free' : p.priceUsdMonthly > 0 ? `${fmtUsd(p.priceUsdMonthly)} / month` : 'No price set');
export const yearlyText = (p) => (p.priceUsdYearly > 0 ? `${fmtUsd(p.priceUsdYearly)} / year` : 'No yearly option');

/** How much cheaper a year is than twelve months, as a whole percent (0 when there is no saving to show). */
export function savePercent(p) {
  if (!(p.priceUsdMonthly > 0) || !(p.priceUsdYearly > 0)) return 0;
  return Math.max(0, Math.round((1 - p.priceUsdYearly / (p.priceUsdMonthly * 12)) * 100));
}

export const NOT_IN_APP_HELP = 'The app lists every enabled plan straight from this catalogue, so changes reach it without an update.';

/** Name-side badges: Built-in, Archived, Free trial plan, Not in the app yet. */
export function planBadges(p) {
  const out = [];
  if (p.free) out.push(badge('Built-in', 'neutral', 'lock'));
  if (!p.active) out.push(badge('Disabled', 'warn', 'archive'));
  if (p.isTrialPlan) out.push(badge('Free trial plan', 'info', 'gift'));
  if (!p.inApp) {
    const b = badge('Not in the app yet', 'brand', 'info');
    b.title = NOT_IN_APP_HELP;
    out.push(b);
  }
  return h('span', { class: 'badge-row' }, out);
}

// ───────── Actions ─────────

const people = (n) => (n === 1 ? '1 person is' : `${fmtNum(n)} people are`);

/** Runs a plan change; refreshes the cached catalogue whether it worked or not, so the pages never show stale names. */
async function mutate(fn) {
  try {
    return await fn();
  } finally {
    invalidate();
  }
}

export const saveActive = (p, active) => mutate(() => put(`/plans/${p.id}`, { active }));

export async function archivePlan(p) {
  const n = p.subscribers.total;
  const ok = await confirmDialog({
    title: `Disable ${p.name}?`,
    message: `${n ? `${people(n)} on ${p.name} and keep${n === 1 ? 's' : ''} it until their access ends. ` : ''}Nobody new can get ${p.name}: it is hidden from the app’s plan list and the plan picker. You can enable it again at any time.`,
    confirmLabel: 'Disable plan',
    onConfirm: () => saveActive(p, false),
  });
  if (ok) toast(`${p.name} disabled`);
  return ok;
}

export async function restorePlan(p) {
  const ok = await confirmDialog({
    title: `Enable ${p.name}?`,
    message: `${p.name} goes back on sale: it appears in the app’s plan list again and can be given to people.`,
    confirmLabel: 'Enable plan',
    onConfirm: () => saveActive(p, true),
  });
  if (ok) toast(`${p.name} enabled`);
  return ok;
}

export async function resetPlan(p) {
  const n = p.subscribers.total;
  const ok = await confirmDialog({
    title: `Reset ${p.name} to its defaults?`,
    message: `Name, description, features, limits, prices and product ids on ${p.name} go back to the numbers that shipped with the server.${n ? ` ${people(n)} on ${p.name} and get the default limits straight away.` : ''}`,
    confirmLabel: 'Reset to defaults',
    danger: true,
    onConfirm: () => mutate(() => post(`/plans/${p.id}/reset`)),
  });
  if (ok) toast(`${p.name} reset to its defaults`);
  return ok;
}

export async function deletePlan(p) {
  const ok = await confirmDialog({
    title: `Delete ${p.name}?`,
    message: `This removes ${p.name} (${p.id}) from the catalogue for good and from the app’s plan list right away. Nobody is on it, so no one is affected. Its change history stays in the audit log.`,
    confirmLabel: 'Delete plan',
    danger: true,
    onConfirm: () => mutate(() => del(`/plans/${p.id}`)),
  });
  if (ok) toast(`${p.name} deleted`);
  return ok;
}

/**
 * The ⋯ menu entries for a plan. `done(kind)` runs after a change succeeded
 * (kind is 'archive', 'restore', 'reset' or 'delete').
 */
export function planMenuItems(p, done) {
  const items = [];
  if (!p.free) {
    items.push(
      p.active
        ? p.isTrialPlan
          ? { label: 'Disable plan', icon: 'archive', disabled: true, hint: 'This plan is what the free trial grants. Pick another trial plan first.', onSelect: () => {} }
          : { label: 'Disable plan', icon: 'archive', onSelect: () => archivePlan(p).then((ok) => ok && done('archive')) }
        : { label: 'Enable plan', icon: 'undo', onSelect: () => restorePlan(p).then((ok) => ok && done('restore')) },
    );
  }
  if (p.builtIn) items.push({ label: 'Reset to defaults', icon: 'undo', onSelect: () => resetPlan(p).then((ok) => ok && done('reset')) });
  if (items.length) items.push('separator');
  items.push(
    p.canDelete
      ? { label: 'Delete plan', icon: 'trash', danger: true, onSelect: () => deletePlan(p).then((ok) => ok && done('delete')) }
      : { label: 'Delete plan', icon: 'trash', danger: true, disabled: true, hint: p.deleteBlockedReason, onSelect: () => {} },
  );
  return items;
}

// ───────── Free trial ─────────

/**
 * Edit what the free trial grants: how many days, and which plan (Free = no trial). Resolves true once saved.
 * The form always starts from the server's current setting (never the page's copy, which can be hours old), and the
 * save says what it started from so the server refuses it if someone changed the trial in between.
 */
export async function trialDialog() {
  let trial;
  try {
    trial = (await loadPlans({ fresh: true })).trial;
  } catch (e) {
    toast(e instanceof ApiError ? e.message : 'Could not load the trial setting. Try again.', 'error');
    return false;
  }
  const plans = [{ id: 'free', name: `${planLabel('free')} (no trial)` }, ...activePaidPlans()];
  const ok = await formDialog({
    title: 'Free trial',
    description: 'What a new account gets for free before it has to pay. A trial that already started keeps the plan and the end date it was given.',
    fields: [
      { name: 'days', label: 'Trial length (days)', type: 'number', value: String(trial.days), min: 1, max: 90, required: true, hint: 'Between 1 and 90 days.' },
      { name: 'plan', label: 'Plan during the trial', type: 'select', value: trial.plan, required: true, options: plans.map((p) => ({ value: p.id, label: p.name })), hint: 'Pick Free to turn the trial off: new accounts stay on Free and trials already running end. Only plans on sale can be given as a trial.' },
    ],
    submitLabel: 'Save trial',
    onSubmit: (v) => mutate(() => put('/trial-settings', { days: Number(v.days), plan: v.plan, expect: { days: trial.days, plan: trial.plan } })),
  });
  if (ok) toast('Free trial updated');
  return ok;
}

/** A tinted note: callout('info', node). Tones: info, warn, danger, ok. */
export const callout = (tone, ...children) => h('div', { class: `callout callout-${tone}`, role: 'note' }, icon(tone === 'ok' ? 'circleCheck' : tone === 'info' ? 'info' : 'alert', 18), h('p', null, children));

export const membersText = (p) => plural(p.subscribers.total, 'member');
