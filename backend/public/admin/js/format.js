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
  'admin.2fa.enable': 'Turned on two-step sign-in',
  'admin.2fa.disable': 'Turned off two-step sign-in',
  'admin.2fa.recovery_codes': 'Made new recovery codes',
  'admin.2fa.reset': 'Reset an admin’s two-step sign-in',
  'admin.create': 'Added an admin',
  'admin.disable': 'Disabled an admin',
  'admin.enable': 'Enabled an admin',
  'admin.update': 'Edited an admin',
  'admin.delete': 'Removed an admin',
  'admin.password_reset': 'Reset an admin’s password',
  'admin.unlock': 'Unlocked an admin’s sign-in',
  'settings.security.update': 'Changed admin security rules',
  'settings.retention.update': 'Changed data retention',
  'maintenance.run': 'Ran maintenance jobs',
  'maintenance.test_accounts': 'Deleted test accounts',
  'announcement.schedule': 'Scheduled announcement',
  'announcement.cancel': 'Cancelled announcement',
  'feedback.status': 'Changed feedback status',
  'feedback.reply': 'Replied to feedback',
  'user.export_data': 'Exported a person’s data',
  'paper.delete': 'Removed a question paper',
  'qset.delete': 'Removed a question set',
  'bank.delete': 'Removed a bank question',
  'doc.delete': 'Removed a library item',
  'class.new_code': 'Made a new class join code',
  'class.remove_member': 'Removed a student from a class',
  'error.resolve': 'Resolved an app error',
  'error.reopen': 'Reopened an app error',
  'error.delete': 'Deleted an app error',
  'custom_ai.grant': 'Gave custom AI access',
  'custom_ai.revoke': 'Took back custom AI access',
  'custom_ai.disable': 'Switched off a custom AI model',
  'custom_ai.remove': 'Deleted a custom AI model',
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
  'admin.delete': 'danger', 'maintenance.test_accounts': 'danger',
  'admin.disable': 'warn', 'admin.2fa.disable': 'warn', 'admin.2fa.reset': 'warn', 'admin.password_reset': 'warn', 'announcement.cancel': 'warn',
  'admin.create': 'success', 'admin.enable': 'success', 'admin.unlock': 'success', 'admin.2fa.enable': 'success', 'feedback.reply': 'success',
  'paper.delete': 'danger', 'qset.delete': 'danger', 'bank.delete': 'danger', 'doc.delete': 'danger', 'error.delete': 'danger', 'custom_ai.remove': 'danger',
  'class.remove_member': 'warn', 'class.new_code': 'warn', 'custom_ai.revoke': 'warn', 'custom_ai.disable': 'warn', 'error.reopen': 'warn',
  'error.resolve': 'success', 'custom_ai.grant': 'success',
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
  ipAllowlist: 'IP allowlist', requireTwoFactor: 'two-step requirement',
};
const FEEDBACK_STATUS = { new: 'new', read: 'read', resolved: 'resolved' };
const keepFor = (days) => (days ? `${fmtNum(days)} days` : 'forever');

/** The facts in an audit `details` object, one short phrase each. */
export function detailParts(action, d = {}) {
  const parts = [];
  if (d.reason) parts.push(`“${d.reason}”`);
  if (action === 'feedback.status' && d.from && d.to) parts.push(`${FEEDBACK_STATUS[d.from] ?? d.from} → ${FEEDBACK_STATUS[d.to] ?? d.to}`);
  else if (d.from && d.to) parts.push(`${PLAN_LABEL[d.from] ?? d.from} → ${PLAN_LABEL[d.to] ?? d.to}`);
  else if (d.plan) parts.push(`${PLAN_LABEL[d.plan] ?? d.plan}`);
  if (d.forever) parts.push('no end date');
  if (Array.isArray(d.changed)) parts.push(d.changed.length ? `changed ${d.changed.map((k) => (action.startsWith('plan.') ? (CHANGE_LABEL[k] ?? k.replace(/^limits\./, '').replace(/([A-Z])/g, ' $1').toLowerCase()) : (CHANGE_LABEL[k] ?? k))).join(', ')}` : 'nothing changed');
  if (action === 'settings.security.update') {
    if (d.requireTwoFactor !== undefined) parts.push(d.requireTwoFactor ? 'two-step sign-in required' : 'two-step sign-in optional');
    if (d.ipAllowlist !== undefined) parts.push(d.ipAllowlist ? `${fmtNum(d.ipAllowlist)} allowed address${d.ipAllowlist === 1 ? '' : 'es'}` : 'any network');
  }
  if (action === 'settings.retention.update' && d.aiUsageDays !== undefined) parts.push(`AI usage kept ${d.was !== undefined ? `${keepFor(d.was)} → ` : ''}${keepFor(d.aiUsageDays)}`);
  if (action === 'maintenance.run') {
    if (d.announcements) parts.push(d.announcements.ok ? `${fmtNum(d.announcements.sent ?? 0)} announcements sent` : 'announcements failed');
    if (d.retention) parts.push(d.retention.ok ? `${fmtNum(d.retention.deleted ?? 0)} old AI usage rows deleted` : 'retention failed');
  }
  if (action === 'maintenance.test_accounts') parts.push(`${fmtNum(d.users ?? 0)} users, ${fmtNum(d.admins ?? 0)} admins removed`);
  if (action === 'admin.update' && d.name !== undefined) parts.push(d.name ? `name: ${d.name}` : 'name cleared');
  if (action === 'admin.login' && d.twoFactor) parts.push(d.twoFactor === 'recovery' ? `with a recovery code (${fmtNum(d.recoveryCodesLeft ?? 0)} left)` : 'with two-step code');
  if (d.scheduledAt) parts.push(`for ${fmtDateTime(d.scheduledAt)}`);
  if (action === 'announcement.send' && d.scheduled) parts.push('on schedule');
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
  if (action === 'user.delete' && d.appStoreRenews) parts.push('App Store subscription still renews');
  if (action === 'subscriptions.export' && d.count !== undefined) parts.push(`${fmtNum(d.count)} rows`);
  if (action === 'audit.export' && d.count !== undefined) parts.push(`${fmtNum(d.count)} rows`);
  if (action === 'usage.export' && d.count !== undefined) parts.push(`${fmtNum(d.count)} ${d.role ?? 'person'}s · last ${d.days} days`);
  if (action === 'users.export' && d.count !== undefined) parts.push(`${fmtNum(d.count)} ${d.selected ? 'selected ' : ''}rows`);
  if (action === 'user.export_data' && d.items !== undefined) parts.push(`${fmtNum(d.items)} items`);
  if (['paper.delete', 'qset.delete', 'bank.delete', 'doc.delete'].includes(action) && d.title) parts.push(`“${String(d.title).slice(0, 60)}”`);
  if (action.startsWith('class.') && d.class) parts.push(`class: ${d.class}`);
  if (action === 'class.remove_member' && d.student) parts.push(d.student);
  if (action.startsWith('error.') && d.reports !== undefined) parts.push(`${fmtNum(d.reports)} report${d.reports === 1 ? '' : 's'}`);
  if (action.startsWith('custom_ai.') && d.model) parts.push(`model: ${d.model}`);
  return parts;
}

/** Short human summary of an audit `details` object. */
export const describeDetails = (action, d) => detailParts(action, d).join(' · ');
