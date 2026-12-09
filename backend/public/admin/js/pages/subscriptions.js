import { download, get, post } from '../api.js';
import { asyncRegion, attempt, avatar, badge, btn, card, confirmDialog, dataTable, emptyState, formDialog, link, pageHeader, pager, searchBox, segmented, statCard, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { filterChips, filterMenu } from '../filters.js';
import { fmtDate, fmtDateTime, fmtNum, isForever, relTime } from '../format.js';
import { actionMenu } from '../menu.js';
import { paidFilterOptions, paidPlans, planLabel } from '../plansStore.js';
import { replaceQuery } from '../router.js';
import { changePlanDialog, grantPlanDialog } from './planDialog.js';
import { copyText } from './userActions.js';
import { planBadge } from './users.js';

const STATE_TABS = [
  { value: 'current', label: 'Current' },
  { value: 'paid', label: 'Paid' },
  { value: 'trial', label: 'Trials' },
  { value: 'lapsed', label: 'Lapsed' },
  { value: 'all', label: 'All' },
  { value: 'events', label: 'Events' },
];
const PLANS = paidFilterOptions(); // refreshed from the plan catalogue each time the page opens
const SOURCES = [{ value: '', label: 'Any source' }, { value: 'apple', label: 'App Store' }, { value: 'admin', label: 'Admin grant' }, { value: 'trial', label: 'Free trial' }];
const RENEWALS = [{ value: '', label: 'Any' }, { value: 'renews', label: 'Renews automatically' }, { value: 'ends', label: 'Won’t renew' }];
const ENDS = [{ value: '', label: 'Any time' }, { value: '7d', label: 'Within 7 days' }, { value: '30d', label: 'Within 30 days' }];

const FIELDS = [
  { key: 'plan', label: 'Plan', options: PLANS },
  { key: 'source', label: 'Source', options: SOURCES },
  { key: 'renewal', label: 'Renewal', options: RENEWALS },
  { key: 'ends', label: 'Ends', options: ENDS },
];
const FILTER_KEYS = FIELDS.map((f) => f.key);

const STATUS = {
  active: ['Active', 'success'],
  cancelled: ['Won’t renew', 'warn'],
  grace: ['Grace period', 'warn'],
  trial: ['Trial', 'info'],
  billing_retry: ['Billing issue', 'danger'],
  expired: ['Expired', 'neutral'],
  revoked: ['Revoked', 'danger'],
  free: ['Free', 'neutral'],
};
const SOURCE = { apple: 'App Store', apple_notification: 'App Store', stripe: 'Card payment', trial: 'Free trial', admin: 'Admin grant' };

// SUBSCRIBED / ADMIN_SET_PLAN → a readable label, tinted by what happened
const eventBadge = (type) => {
  const label = type.toLowerCase().replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase());
  const tone = /revoke|expire|cancel|refund|fail|lapse|reset/i.test(type) ? 'warn' : /subscribed|grant|renew|start|set_plan|extend|purchase/i.test(type) ? 'success' : 'neutral';
  return badge(label, tone);
};

const person = (email, name, id) =>
  h('a', { class: 'user-cell', href: `#/users/${id}` }, avatar(name, email, 32), h('span', { class: 'user-cell-text' }, h('strong', null, name || email.split('@')[0]), h('span', null, email)));

// "Ends 31 Dec 2027" over "in 394 days"; a trial says so, and "No end date" stands alone.
function endsCell(r) {
  if (!r.expiresAt) return '—';
  if (isForever(r.expiresAt)) return h('span', { class: 'cell-2' }, h('span', null, 'No end date'), h('small', null, 'Until revoked'));
  const verb = r.source === 'trial' ? 'Trial ends' : r.autoRenew ? 'Renews' : 'Ends';
  return h('span', { class: 'cell-2', title: fmtDateTime(r.expiresAt) }, h('span', null, `${verb} ${fmtDate(r.expiresAt)}`), h('small', null, relTime(r.expiresAt)));
}

// "Free trial" over "Starter plan": where the access comes from, and which plan it gives.
function sourceCell(r) {
  const env = r.environment && r.environment !== 'admin' && r.environment !== 'Production' ? ` (${r.environment})` : '';
  const source = (SOURCE[r.source] ?? '—') + env;
  if (!r.plan || r.plan === 'free') return source;
  return h('span', { class: 'cell-2' }, h('span', null, source), h('small', null, `${planLabel(r.plan)} plan`));
}

function saveFile(blob, name) {
  const url = URL.createObjectURL(blob);
  const a = h('a', { href: url, download: name });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}

export default function subscriptionsPage({ query }) {
  PLANS.splice(0, PLANS.length, ...paidFilterOptions());
  const state = { state: query.state ?? 'current', q: query.q ?? '', page: Number(query.page) || 1 };
  for (const f of FIELDS) state[f.key] = f.options.some((o) => o.value === query[f.key]) ? query[f.key] : '';
  const events = () => state.state === 'events';
  const filtered = () => Boolean(state.q || FILTER_KEYS.some((k) => state[k]));

  const region = asyncRegion({
    label: 'Loading subscriptions…',
    load: () => (events() ? get('/subscription-events', { page: state.page }) : get('/subscriptions', { ...state })),
    emptyWhen: (d) => d.total === 0,
    empty: () => (events() ? emptyState({ iconName: 'card', title: 'No billing events yet', text: 'Trials, App Store notifications and admin grants are logged here.' }) : emptyState({ iconName: 'card', title: 'No subscriptions here', text: filtered() ? 'Try a different search or filter.' : 'Nothing matches this view yet.' })),
    view: (d) =>
      h(
        'div',
        null,
        events()
          ? dataTable({
              caption: 'Billing events',
              rows: d.items,
              columns: [
                { label: 'When', render: (e) => h('span', { title: fmtDateTime(e.at) }, `${fmtDateTime(e.at)}`) },
                { label: 'User', render: (e) => (e.userId && e.email ? person(e.email, e.name, e.userId) : h('span', { class: 'muted' }, 'Not linked to an account')) },
                { label: 'Event', render: (e) => eventBadge(e.type) },
                { label: 'Detail', render: (e) => e.subtype || '—' },
                { label: 'Source', render: (e) => SOURCE[e.source] ?? e.source },
              ],
            })
          : dataTable({
              caption: 'Subscriptions',
              rows: d.items,
              rowHref: (r) => `#/users/${r.userId}`,
              columns: [
                { label: 'User', render: (r) => person(r.email, r.name, r.userId) },
                { label: 'Plan', render: (r) => planBadge(r.plan) },
                { label: 'Status', render: (r) => badge(...(STATUS[r.status] ?? [r.status, 'neutral'])) },
                { label: 'Source', render: sourceCell },
                { label: 'Ends / renews', render: endsCell },
                {
                  label: 'Actions',
                  className: 'actions',
                  render: (r) =>
                    h(
                      'div',
                      { class: 'btn-row btn-row-tight row-actions' },
                      btn(r.source === 'apple' ? 'View' : 'Change plan', { size: 'sm', onclick: () => manage(r) }),
                      actionMenu({ label: `More actions for ${r.email}`, items: rowItems(r) }),
                    ),
                },
              ],
            }),
        pager(d, (page) => change({ page }), events() ? 'events' : 'subscriptions'),
      ),
  });

  const stats = asyncRegion({
    load: () => get('/subscriptions/summary'),
    skeleton: 'stats',
    view: (d) =>
      h(
        'div',
        { class: 'stat-grid' },
        statCard({
          label: 'Active subscriptions',
          value: fmtNum(d.current),
          sub: h('span', { class: 'stat-trend' }, icon('trend', 14), d.newThisWeek ? `+${fmtNum(d.newThisWeek)} this week` : 'None new this week'),
          href: '#/subscriptions',
        }),
        statCard({ label: 'Paid plans', value: fmtNum(d.paid), sub: paidPlans().map((p) => `${p.name} ${fmtNum(d.byPlan?.[p.id] ?? d[p.id] ?? 0)}`).join(' · '), href: '#/subscriptions?state=paid' }),
        statCard({ label: 'Active trials', value: fmtNum(d.trials), sub: d.trialsEnding ? `${fmtNum(d.trialsEnding)} ending within 7 days` : 'None ending soon', href: '#/subscriptions?state=trial' }),
        statCard({ label: 'Admin grants', value: fmtNum(d.adminGrants), sub: d.adminForever ? `${fmtNum(d.adminForever)} with no end date` : 'All have an end date', href: '#/subscriptions?state=paid&source=admin' }),
      ),
  });
  const refreshAll = () => {
    stats.refresh();
    region.refresh();
  };

  const manage = (r) =>
    changePlanDialog({
      userId: r.userId,
      email: r.email,
      name: r.name,
      current: { plan: r.plan, adminGranted: r.source === 'admin', expiresAt: r.expiresAt, source: r.source, autoRenew: r.autoRenew },
    }).then((ok) => ok && refreshAll());

  function rowItems(r) {
    const items = [
      { label: 'View user', icon: 'users', onSelect: () => (location.hash = `#/users/${r.userId}`) },
      { label: 'Copy email', icon: 'copy', onSelect: () => copyText(r.email, 'Email copied') },
    ];
    const extra = [];
    if (r.source === 'trial') {
      extra.push({
        label: 'Extend trial',
        icon: 'clock',
        onSelect: () =>
          formDialog({
            title: 'Extend the trial',
            description: `Adds days to the end of ${r.email}’s current trial.`,
            fields: [{ name: 'days', label: 'Days', type: 'number', value: '7', min: 1, max: 90, required: true, hint: 'Between 1 and 90.' }],
            submitLabel: 'Extend trial',
            onSubmit: (v) => post(`/users/${r.userId}/trial/extend`, { days: Number(v.days) }),
          }).then((ok) => {
            if (ok) {
              toast('Trial extended');
              refreshAll();
            }
          }),
      });
    }
    if (r.source === 'admin') {
      extra.push({
        label: 'Revoke grant',
        icon: 'ban',
        danger: true,
        onSelect: () =>
          confirmDialog({ title: 'End the granted plan now?', message: `${r.email} goes back to the Free plan immediately.`, confirmLabel: 'Revoke grant', danger: true, onConfirm: () => post(`/users/${r.userId}/subscription/revoke`) }).then((ok) => {
            if (ok) {
              toast('Granted plan ended');
              refreshAll();
            }
          }),
      });
    }
    return extra.length ? [...items, 'separator', ...extra] : items;
  }

  const exportBtn = btn('Export CSV', { icon: 'download', onclick: () => exportCsv() });
  async function exportCsv() {
    exportBtn.disabled = true;
    const file = await attempt(() => download('/subscriptions/export', { ...state, page: undefined }));
    exportBtn.disabled = events();
    if (file && file !== true) {
      saveFile(file.blob, file.name);
      toast('CSV downloaded');
    }
  }
  const grantBtn = btn('Grant plan', { variant: 'primary', icon: 'userPlus', onclick: () => grantPlanDialog().then((ok) => ok && refreshAll()) });

  function change(patch) {
    Object.assign(state, patch);
    if (!('page' in patch)) state.page = 1;
    paintFilters();
    replaceQuery('/subscriptions', {
      ...state,
      state: state.state === 'current' ? '' : state.state,
      ...(events() ? Object.fromEntries(['q', ...FILTER_KEYS].map((k) => [k, ''])) : {}),
    });
    region.refresh();
  }

  const tabs = segmented({ label: 'View', options: STATE_TABS, value: state.state, onChange: (v) => change({ state: v }) });
  const search = searchBox({ placeholder: 'Search name or email', value: state.q, onInput: (q) => change({ q }) });
  const menu = filterMenu({
    fields: FIELDS,
    values: () => state,
    onChange: change,
    onClear: () => change(Object.fromEntries(FILTER_KEYS.map((k) => [k, '']))),
  });
  const chips = filterChips({ fields: FIELDS, values: () => state, onRemove: (key) => change({ [key]: '' }) });
  const clearBtn = btn('Clear all', { variant: 'ghost', size: 'sm', icon: 'x', onclick: () => {
    search.querySelector('input').value = '';
    change({ q: '', ...Object.fromEntries(FILTER_KEYS.map((k) => [k, ''])) });
  } });
  // search + filters only apply to the subscription lists, not the billing-events feed
  const filters = h('div', { class: 'page-filters' }, search, menu.el, clearBtn);
  function paintFilters() {
    filters.hidden = events();
    exportBtn.disabled = events();
    exportBtn.title = events() ? 'Billing events can’t be exported. Pick another view.' : 'Download the rows that match the current view and filters';
    menu.sync();
    chips.sync();
    chips.el.hidden = events() || !chips.el.childElementCount;
    clearBtn.hidden = !filtered();
  }
  paintFilters();

  region.refresh();
  stats.refresh();
  const head = pageHeader({ title: 'Subscriptions', subtitle: 'Paid plans, trials and billing activity. Billing itself lives in the App Store.', actions: [filters, exportBtn, grantBtn] });
  head.append(h('div', { class: 'page-tabs' }, tabs));
  const el = h(
    'div',
    { class: 'sub-page' },
    head,
    h('div', { class: 'stack-lg' }, stats, card({ className: 'card-flush sub-card' }, chips.el, region)),
  );
  el.destroy = () => {
    menu.destroy();
    region.dispose();
    stats.dispose();
  };
  return el;
}
