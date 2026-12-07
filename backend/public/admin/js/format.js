const num = new Intl.NumberFormat('en-US');
const date = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', year: 'numeric' });
const time = new Intl.DateTimeFormat('en-GB', { hour: '2-digit', minute: '2-digit' });
const shortDay = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', timeZone: 'UTC' });

export const fmtNum = (n) => num.format(n ?? 0);
export const fmtUsd = (n) => `$${(n ?? 0).toLocaleString('en-US', { minimumFractionDigits: 0, maximumFractionDigits: 2 })}`;
export const fmtDate = (iso) => (iso ? date.format(new Date(iso)) : '—');
export const fmtDateTime = (iso) => (iso ? `${date.format(new Date(iso))}, ${time.format(new Date(iso))}` : '—');
/** "2026-11-04" → "4 Nov" */
export const fmtDay = (day) => shortDay.format(new Date(`${day}T00:00:00Z`));
/** Token counts read better compact: 1,240 → "1.2k", 3,400,000 → "3.4M". */
export const fmtTokens = (n) => {
  const v = Number(n ?? 0);
  if (v >= 1e6) return `${(v / 1e6).toFixed(v >= 1e7 ? 0 : 1)}M`;
  if (v >= 1e4) return `${Math.round(v / 1e3)}k`;
  if (v >= 1e3) return `${(v / 1e3).toFixed(1)}k`;
  return fmtNum(v);
};
export const fmtMs = (ms) => (ms == null ? '—' : ms >= 1000 ? `${(ms / 1000).toFixed(1)} s` : `${Math.round(ms)} ms`);
/** An admin grant "forever" is stored as year 2100. */
export const isForever = (iso) => Boolean(iso) && new Date(iso).getUTCFullYear() >= 2099;
export const fmtEnd = (iso) => (isForever(iso) ? 'No end date' : fmtDate(iso));
export const pct = (part, total) => (total > 0 ? Math.round((part / total) * 100) : 0);
export const plural = (n, one, many = `${one}s`) => `${fmtNum(n)} ${n === 1 ? one : many}`;

const UNITS = [
  ['year', 365 * 24 * 3600],
  ['month', 30 * 24 * 3600],
  ['day', 24 * 3600],
  ['hour', 3600],
  ['minute', 60],
];

/** "3 hours ago" / "in 2 days". */
export function relTime(iso, now = Date.now()) {
  if (!iso) return 'never';
  const secs = Math.round((new Date(iso).getTime() - now) / 1000);
  const abs = Math.abs(secs);
  if (abs < 45) return 'just now';
  for (const [name, size] of UNITS) {
    if (abs >= size || name === 'minute') {
      const n = Math.max(1, Math.round(abs / size));
      const label = `${n} ${name}${n === 1 ? '' : 's'}`;
      return secs < 0 ? `${label} ago` : `in ${label}`;
    }
  }
  return '';
}

export const initials = (name, email) => {
  const source = (name || email || '?').trim();
  const parts = source.split(/[\s@._-]+/).filter(Boolean);
  return ((parts[0]?.[0] ?? '?') + (parts.length > 1 ? parts[1][0] : '')).toUpperCase();
};

// A shared registry: plansStore.js fills in custom plans' names once the catalogue loads. Unknown ids read as the id.
export const PLAN_LABEL = { free: 'Free', trial: 'Trial', pro: 'Starter', max: 'Pro' };
export const ROLE_LABEL = { student: 'Student', teacher: 'Teacher' };

export const ACTION_LABEL = {
  'user.suspend': 'Suspended account',
  'user.unsuspend': 'Reinstated account',
  'user.unlock': 'Unlocked sign-in',
  'user.revoke_sessions': 'Signed out all devices',
  'user.revoke_session': 'Signed out a device',
  'user.delete': 'Deleted account',
  'user.invite': 'Invited a user',
  'user.send_reset': 'Sent a password reset code',
  'users.export': 'Exported users to CSV',
  'usage.export': 'Exported usage report to CSV',
  'subscriptions.export': 'Exported subscriptions to CSV',
  'audit.export': 'Exported audit log to CSV',
  'subscription.set': 'Changed plan',
  'subscription.grant': 'Granted a plan',
  'subscription.revoke': 'Revoked a plan grant',
  'trial.extend': 'Extended trial',
  'trial.reset': 'Reset trial',
  'ai.block': 'Blocked AI',
  'ai.unblock': 'Allowed AI',
  'ai.reset_quota': 'Reset AI quota',
  'settings.ai.update': 'Changed AI settings',
  'settings.ai.reset': 'Reset AI settings to defaults',
  'settings.ai.test': 'Tested AI connection',
  'announcement.send': 'Sent announcement',
  'plan.create': 'Created a plan',
  'plan.update': 'Edited a plan',
  'plan.delete': 'Deleted a plan',
  'plan.reset': 'Reset a plan to its defaults',
  'plan.trial.update': 'Changed the free trial',
  'admin.login': 'Signed in',
  'admin.logout': 'Signed out',
  'admin.password_change': 'Changed password',
};
export const actionLabel = (code) => ACTION_LABEL[code] ?? code;

/** How an audit action reads at a glance: danger = destroys, warn = takes something away, success = gives or restores. */
const ACTION_TONE = {
  'user.delete': 'danger',
  'user.suspend': 'warn', 'user.revoke_sessions': 'warn', 'user.revoke_session': 'warn', 'user.send_reset': 'warn',
  'subscription.revoke': 'warn', 'trial.reset': 'warn', 'ai.block': 'warn', 'ai.reset_quota': 'warn', 'settings.ai.reset': 'warn',
  'plan.delete': 'danger', 'plan.reset': 'warn', 'plan.create': 'success',
  'user.unsuspend': 'success', 'user.unlock': 'success', 'user.invite': 'success',
  'subscription.set': 'success', 'subscription.grant': 'success', 'trial.extend': 'success', 'ai.unblock': 'success',
};
export const actionTone = (code) => ACTION_TONE[code] ?? 'neutral';

// Plan fields as the audit log stores them (`limits.*` keys show the bare limit name).
const CHANGE_LABEL = {
  priceUsdMonthly: 'monthly price', priceUsdYearly: 'yearly price', productId: 'monthly product id', productIdYearly: 'yearly product id',
  active: 'availability', days: 'trial length', plan: 'trial plan', name: 'name', description: 'description', rank: 'rank',
  'limits.aiQuizzesPerMonth': 'AI quizzes per month', 'limits.aiRequestsPerDay': 'AI requests per day', 'limits.maxContextChars': 'text sent to the AI',
  'limits.maxQuestionsPerQuiz': 'questions per quiz', 'limits.maxFilesPerQuiz': 'files per quiz', 'limits.maxPdfMb': 'PDF size', 'limits.maxImageMb': 'image size',
  'limits.maxHardDifficulty': 'hard difficulty', 'limits.canRegenerate': 'regenerate a quiz', 'limits.maxSavedQuizzes': 'saved quizzes',
  'limits.maxLibraryDocs': 'library items', 'limits.adFree': 'no ads', 'limits.priorityAi': 'priority AI',
};

/** The facts in an audit `details` object, one short phrase each. */
export function detailParts(action, d = {}) {
  const parts = [];
  if (d.reason) parts.push(`“${d.reason}”`);
  if (d.from && d.to) parts.push(`${PLAN_LABEL[d.from] ?? d.from} → ${PLAN_LABEL[d.to] ?? d.to}`);
  else if (d.plan) parts.push(`${PLAN_LABEL[d.plan] ?? d.plan}`);
  if (d.forever) parts.push('no end date');
  if (Array.isArray(d.changed)) parts.push(d.changed.length ? `changed ${d.changed.map((k) => (action.startsWith('plan.') ? (CHANGE_LABEL[k] ?? k.replace(/^limits\./, '').replace(/([A-Z])/g, ' $1').toLowerCase()) : k)).join(', ')}` : 'nothing changed');
  if (action === 'plan.create') {
    if (d.price !== undefined) parts.push(d.price > 0 ? `$${d.price} a month` : 'no price yet');
    if (d.rank !== undefined) parts.push(`rank ${d.rank}`);
  }
  if (action === 'settings.ai.test') parts.push(d.ok ? `OK (${d.model})` : 'failed');
  if (d.days) parts.push(`${d.days} day${d.days === 1 ? '' : 's'}`);
  if (d.until && !d.forever) parts.push(`until ${fmtDate(d.until)}`);
  if (d.note) parts.push(`note: ${d.note}`);
  if (d.audience) parts.push(`to ${d.audience}`);
  if (d.recipients !== undefined) parts.push(`${fmtNum(d.recipients)} recipients`);
  if (d.released !== undefined) parts.push(`${fmtNum(d.released)} given back`);
  if (d.role && (action === 'user.delete' || action === 'user.invite')) parts.push(d.role);
  if (action === 'subscriptions.export' && d.count !== undefined) parts.push(`${fmtNum(d.count)} rows`);
  if (action === 'audit.export' && d.count !== undefined) parts.push(`${fmtNum(d.count)} rows`);
  if (action === 'usage.export' && d.count !== undefined) parts.push(`${fmtNum(d.count)} ${d.role ?? 'person'}s · last ${d.days} days`);
  if (action === 'users.export' && d.count !== undefined) parts.push(`${fmtNum(d.count)} ${d.selected ? 'selected ' : ''}rows`);
  return parts;
}

/** Short human summary of an audit `details` object. */
export const describeDetails = (action, d) => detailParts(action, d).join(' · ');
