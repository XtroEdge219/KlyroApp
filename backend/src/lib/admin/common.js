import { badRequest, notFound } from '../http.js';
import { PAID_PLAN_IDS } from '../plans.js';

export const DAY_MS = 24 * 60 * 60 * 1000;

/**
 * Which bucket an account falls in right now: its paid plan, 'trial', or 'free'.
 * SQL twin of resolveEntitlement() in subscriptions.js (keep them in step; a test checks it).
 * @param {string} s alias of the `subscriptions` table (LEFT JOINed, so it may be all NULL)
 */
export const planBucketSql = (s = 's') => `(CASE
  WHEN ${s}.plan IS NOT NULL AND ${s}.status IN ('active','grace') AND ${s}.access_until > now() THEN ${s}.plan
  WHEN ${s}.trial_ends_at > now() THEN 'trial'
  ELSE 'free' END)`;

// WHERE fragments (on users u) for how someone signs in
export const SIGN_IN = { password: 'u.password_hash IS NOT NULL', google: 'u.google_sub IS NOT NULL', apple: 'u.apple_sub IS NOT NULL' };

/** Every value `planBucketSql` can produce right now: free, trial and each paid plan. */
export const planBuckets = () => ['free', 'trial', ...PAID_PLAN_IDS];

export function pageParams(q, { def = 10, max = 100 } = {}) {
  const page = Math.max(1, Number.parseInt(q.page, 10) || 1);
  const size = Math.min(max, Math.max(1, Number.parseInt(q.pageSize, 10) || def));
  return { page, size, offset: (page - 1) * size };
}

export const pageOf = (rows, total, { page, size }) => ({
  items: rows,
  total,
  page,
  pageSize: size,
  pages: Math.max(1, Math.ceil(total / size)),
});

/** `ILIKE` pattern that matches [text] anywhere, with LIKE wildcards in the input made literal. */
export const containsPattern = (text) => `%${String(text).trim().replace(/[\\%_]/g, '\\$&')}%`;

export function uuidParam(value) {
  if (!/^[0-9a-f-]{36}$/i.test(String(value))) throw notFound();
  return String(value).toLowerCase();
}

export function intField(value, label, { min, max }) {
  const n = typeof value === 'string' && value.trim() !== '' ? Number(value) : value;
  if (!Number.isInteger(n) || n < min || n > max) {
    throw badRequest(`${label} must be a whole number from ${min} to ${max}.`, 'invalid_field');
  }
  return n;
}

export const optionalText = (value, label, max) => {
  const text = typeof value === 'string' ? value.trim() : '';
  if (text.length > max) throw badRequest(`${label} is too long (${max} characters max).`, 'invalid_field');
  return text;
};

/** Midnight UTC, [daysAgo] days back from today. */
export function utcDay(daysAgo = 0, now = new Date()) {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() - daysAgo));
}

export const monthStartUtc = (now = new Date()) =>
  new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1));

// CSV downloads. A cell starting with = + - @ (or a control character) would run as a formula in a
// spreadsheet; a leading ' keeps it text. The BOM lets Excel read UTF-8 names.
export const csvCell = (v) => {
  let text = String(v ?? '');
  if (/^[=+\-@\t\r]/.test(text)) text = `'${text}`;
  return `"${text.replaceAll('"', '""')}"`;
};
/** A CSV file download (one string per line). */
export function csvResponse(name, lines) {
  return new Response('﻿' + lines.join('\r\n') + '\r\n', {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="${name}-${new Date().toISOString().slice(0, 10)}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}
