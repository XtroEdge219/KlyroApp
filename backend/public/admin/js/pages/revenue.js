import { get } from '../api.js';
import { timeChart } from '../charts.js';
import { asyncRegion, avatar, badge, card, dataTable, emptyState, pageHeader, segmented, statCard } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtDateTime, fmtNum, fmtUsd, plural, relTime } from '../format.js';
import { breakdownBar } from '../metrics.js';
import { replaceQuery } from '../router.js';

// Revenue: who pays now, who joined, cancelled or left in the range, refunds, and how many trials turned into payments.
// Built from the App Store / Stripe event trail; admin grants never count.

const RANGES = [
  { value: '30', label: '30d' },
  { value: '90', label: '90d' },
  { value: '365', label: '12m' },
];
const rangeText = (days) => (days === 365 ? 'last 12 months' : `last ${days} days`);
const PLAN_COLORS = ['var(--brand)', 'var(--series-4)', 'var(--series-5)', 'var(--series-3)', 'var(--series-2)'];

const KIND = {
  refund: ['Refund', 'danger', 'undo'],
  cancelled: ['Cancelled renewal', 'warn', 'x'],
  ended: ['Access ended', 'neutral', 'clock'],
  resumed: ['Turned renewal back on', 'success', 'refresh'],
  payment: ['Payment', 'success', 'check'],
};
const SOURCE = { apple: 'App Store', card: 'Card' };

function money(cents, currency) {
  try {
    return new Intl.NumberFormat('en-US', { style: 'currency', currency: currency || 'USD' }).format(cents / 100);
  } catch {
    return `${(cents / 100).toFixed(2)} ${currency}`;
  }
}

const person = (u) =>
  u
    ? h('a', { class: 'user-cell', href: `#/users/${u.id}` }, avatar(u.name, u.email, 32), h('span', { class: 'user-cell-text' }, h('strong', null, u.name || u.email.split('@')[0]), h('span', null, u.email)))
    : h('span', { class: 'muted' }, 'Not linked to an account');

function headline(d) {
  const n = d.now;
  const p = d.period;
  return h(
    'div',
    { class: 'stat-grid' },
    statCard({
      label: 'Paying now',
      value: fmtNum(n.paying),
      sub: n.paying ? `${fmtNum(n.renewing)} renewing · ${fmtNum(n.cancelling)} won’t renew` : 'No paying subscribers yet',
      href: '#/subscriptions?state=paid',
    }),
    statCard({ label: 'Monthly recurring', value: fmtUsd(n.monthlyUsd), sub: 'List price; yearly plans counted per month' }),
    statCard({ label: 'New paying customers', value: fmtNum(p.newPaid), sub: p.resumed ? `${fmtNum(p.resumed)} also turned renewal back on` : `First payment in the ${rangeText(d.days)}` }),
    statCard({
      label: 'Churn',
      value: p.churnRate === null ? '—' : `${p.churnRate}%`,
      sub: p.churnRate === null ? 'Nobody was paying at the start' : `${plural(p.ended, 'subscriber')} left of about ${fmtNum(p.payingAtStart)}`,
    }),
  );
}

function changesCard(d) {
  const p = d.period;
  const series = [
    { key: 'new', label: 'New paying', color: 'var(--series-brand)' },
    { key: 'cancelled', label: 'Cancelled renewal', color: 'var(--series-4)' },
    { key: 'ended', label: 'Access ended', color: 'var(--series-5)' },
    { key: 'refunds', label: 'Refunds', color: 'var(--danger)' },
  ];
  return card(
    { title: 'Subscription changes', subtitle: `Per day, ${rangeText(d.days)} (UTC)` },
    h(
      'div',
      { class: 'mini-stats rev-mini' },
      h('div', { class: 'mini-stat' }, h('strong', null, fmtNum(p.newPaid)), h('span', null, 'new paying')),
      h('div', { class: 'mini-stat' }, h('strong', null, fmtNum(p.cancelled)), h('span', null, 'cancelled renewal')),
      h('div', { class: 'mini-stat' }, h('strong', null, fmtNum(p.ended)), h('span', null, 'access ended')),
    ),
    timeChart({ days: d.daily, series, ariaLabel: `New paying customers, cancellations, ended subscriptions and refunds per day, ${rangeText(d.days)}` }),
  );
}

function trialsCard(d) {
  const t = d.trials;
  const rate = t.conversionRate;
  const ring = h('div', { class: 'rev-rate' }, h('strong', null, rate === null ? '—' : `${rate}%`), h('span', null, 'trial → paid'));
  const meter = h('div', { class: 'rev-meter', role: 'img', 'aria-label': rate === null ? 'No finished trials yet' : `${rate}% of finished trials paid` }, h('span', { class: 'rev-meter-fill' }));
  meter.firstChild.style.width = `${rate ?? 0}%`;
  return card(
    { title: 'Trials', subtitle: `Started in the ${rangeText(d.days)}`, actions: h('span', { class: 'card-glyph', 'aria-hidden': 'true' }, icon('gift', 20)) },
    h(
      'div',
      { class: 'stack' },
      h('div', { class: 'rev-rate-row' }, ring, meter),
      h(
        'div',
        { class: 'mini-stats' },
        h('div', { class: 'mini-stat' }, h('strong', null, fmtNum(t.started)), h('span', null, 'started')),
        h('div', { class: 'mini-stat' }, h('strong', null, fmtNum(t.running)), h('span', null, 'still running')),
        h('div', { class: 'mini-stat' }, h('strong', null, `${fmtNum(t.converted)} / ${fmtNum(t.finished)}`), h('span', null, 'finished and paid')),
      ),
      h('p', { class: 'hint' }, rate === null ? 'No trial in this range has finished yet, so there is no conversion rate.' : 'Counts finished trials whose person paid at any point after the trial began.'),
    ),
  );
}

function refundsCard(d) {
  const p = d.period;
  const withAmount = p.refundAmounts.reduce((s, r) => s + r.count, 0);
  return card(
    { title: 'Refunds', subtitle: `In the ${rangeText(d.days)}`, actions: h('span', { class: 'card-glyph', 'aria-hidden': 'true' }, icon('undo', 20)) },
    p.refunds
      ? h(
          'div',
          { class: 'stack' },
          h('div', { class: 'mini-stats mini-stats-2' }, h('div', { class: 'mini-stat' }, h('strong', { class: 'count-warn' }, fmtNum(p.refunds)), h('span', null, p.refunds === 1 ? 'refund' : 'refunds')), h('div', { class: 'mini-stat' }, h('strong', null, p.refundAmounts.length ? p.refundAmounts.map((r) => money(r.cents, r.currency)).join(' + ') : '—'), h('span', null, 'refunded by card'))),
          withAmount < p.refunds ? h('p', { class: 'hint' }, `${plural(p.refunds - withAmount, 'refund')} came from the App Store, which doesn’t report the amount.`) : null,
        )
      : h('div', { class: 'state state-compact' }, h('span', { class: 'state-icon' }, icon('check', 20)), h('strong', null, 'No refunds'), h('p', null, 'Nobody was refunded in this range.')),
  );
}

function plansCard(d) {
  const items = d.now.byPlan.map((p, i) => ({ label: p.label, value: p.n, color: PLAN_COLORS[i % PLAN_COLORS.length] }));
  return card({ title: 'Paying by plan', subtitle: 'Right now, admin grants excluded' }, breakdownBar(items, { empty: 'No paying subscribers yet' }));
}

function recentCard(d) {
  return card(
    { title: 'Recent changes', subtitle: 'Cancellations, ended subscriptions, refunds and resumed renewals (latest 25)', className: 'card-flush' },
    d.recent.length
      ? dataTable({
          caption: 'Recent subscription changes',
          rows: d.recent,
          columns: [
            { label: 'When', render: (e) => h('span', { class: 'cell-2', title: fmtDateTime(e.at) }, h('span', null, fmtDateTime(e.at)), h('small', null, relTime(e.at))) },
            { label: 'Customer', render: (e) => person(e.user) },
            { label: 'What happened', render: (e) => badge(...(KIND[e.kind] ?? [e.type, 'neutral'])) },
            { label: 'Where', render: (e) => SOURCE[e.source] ?? e.source },
            { label: 'Amount', align: 'right', render: (e) => (e.amountCents != null ? h('strong', { class: 'num' }, money(e.amountCents, e.currency)) : h('span', { class: 'muted' }, '—')) },
          ],
        })
      : emptyState({ iconName: 'trend', title: 'No changes in this range', text: 'Cancellations, refunds and ended subscriptions show up here.' }),
  );
}

export default function revenuePage({ query }) {
  const state = { days: RANGES.some((r) => r.value === query.days) ? query.days : '30' };

  const region = asyncRegion({
    skeleton: 'stats',
    label: 'Loading revenue…',
    load: () => get('/revenue', { days: state.days }),
    view: (d) =>
      h(
        'div',
        { class: 'stack-lg' },
        headline(d),
        h('div', { class: 'grid-2' }, changesCard(d), h('div', { class: 'stack-lg' }, trialsCard(d), refundsCard(d))),
        h('div', { class: 'grid-rev' }, plansCard(d), recentCard(d)),
        h('p', { class: 'hint rev-note' }, icon('info', 14), h('span', null, 'Built from App Store notifications and card payment events. Amounts are list prices, not what the store paid out after fees and tax. Churn = subscribers whose access ended ÷ paying at the start of the range (estimated).')),
      ),
  });

  const range = segmented({
    label: 'Time range',
    value: state.days,
    options: RANGES,
    onChange: (days) => {
      state.days = days;
      replaceQuery('/revenue', { days: days === '30' ? '' : days });
      region.refresh();
    },
  });

  region.refresh();
  const el = h('div', null, pageHeader({ title: 'Revenue', subtitle: 'Paying customers, cancellations, refunds and trial conversion. Admin grants are left out.', actions: range }), region);
  el.destroy = () => region.dispose();
  return el;
}
