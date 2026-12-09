import { download, get } from '../api.js';
import { asyncRegion, attempt, avatar, btn, card, dataTable, emptyState, link, numberedPager, pageHeader, searchBox, toast } from '../components.js';
import { dropdown } from '../dropdown.js';
import { h, icon } from '../dom.js';
import { actionLabel, actionTone, detailParts, fmtDateTime, relTime } from '../format.js';
import { replaceQuery } from '../router.js';

const GROUPS = [
  { value: '', label: 'All', icon: 'activity' },
  { value: 'user', label: 'Accounts', icon: 'users' },
  { value: 'subscription', label: 'Subscriptions', icon: 'card' },
  { value: 'plan', label: 'Plan catalogue', icon: 'layers' },
  { value: 'trial', label: 'Trials', icon: 'gift' },
  { value: 'ai', label: 'AI', icon: 'sparkles' },
  { value: 'announcement', label: 'Announcements', icon: 'megaphone' },
  { value: 'admin', label: 'Admin sign-ins', icon: 'key' },
];

const RANGES = [
  { value: '24h', label: 'Last 24 hours' },
  { value: '7d', label: 'Last 7 days' },
  { value: '30d', label: 'Last 30 days' },
  { value: '90d', label: 'Last 90 days' },
  { value: 'all', label: 'All time' },
];
const DEFAULT_RANGE = '7d';

function saveFile(blob, name) {
  const url = URL.createObjectURL(blob);
  const a = h('a', { href: url, download: name });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}

/** The admin's name is their email; show the local part's initials. */
const adminCell = (email) => h('span', { class: 'user-cell' }, avatar(null, email, 28), h('span', { class: 'audit-admin' }, email));

function targetCell(a) {
  if (!a.targetLabel) return '—';
  // a deleted account has nowhere to link to
  if (a.targetType === 'user' && a.targetId && a.action !== 'user.delete') return link(`#/users/${a.targetId}`, a.targetLabel);
  // a deleted plan has no page; the trial settings live on the plans list
  if (a.targetType === 'plan' && a.targetId && a.action !== 'plan.delete') return link(a.targetId === 'trial' ? '#/plans' : `#/plans/${a.targetId}`, a.targetLabel);
  return h('span', { class: 'audit-target' }, a.targetLabel);
}

function detailsCell(a) {
  const parts = detailParts(a.action, a.details);
  return parts.length ? h('span', { class: 'audit-chips' }, parts.map((p) => h('span', { class: 'audit-chip' }, p))) : '—';
}

export default function auditPage({ query }) {
  const state = {
    range: RANGES.some((r) => r.value === query.range) ? query.range : DEFAULT_RANGE,
    action: GROUPS.some((g) => g.value === query.action) ? query.action : '',
    q: query.q ?? '',
    page: Number(query.page) || 1,
  };
  const rangeLabel = () => RANGES.find((r) => r.value === state.range).label.toLowerCase();
  const filtered = () => Boolean(state.q || state.action);

  const region = asyncRegion({
    label: 'Loading audit log…',
    load: () => get('/audit', { ...state }),
    emptyWhen: (d) => d.total === 0,
    empty: () =>
      emptyState({
        iconName: 'log',
        title: filtered() ? 'No matching entries' : 'Nothing logged in this period',
        text: state.range === 'all' ? 'Every change made from this panel is recorded here.' : `No entries in the ${rangeLabel()}. Try a longer date range.`,
      }),
    view: (d) =>
      h(
        'div',
        null,
        dataTable({
          caption: 'Audit log',
          rows: d.items,
          columns: [
            { label: 'When', className: 'audit-when', render: (a) => h('span', { title: relTime(a.at) }, fmtDateTime(a.at).replace(', ', ' · ')) },
            { label: 'Admin', render: (a) => adminCell(a.admin) },
            {
              label: 'Action',
              render: (a) => h('span', { class: 'action' }, h('span', { class: `audit-pill audit-${actionTone(a.action)}` }, actionLabel(a.action)), h('code', { class: 'mono mono-sm' }, a.action)),
            },
            { label: 'Target', render: targetCell },
            { label: 'Details', render: detailsCell },
            { label: 'IP', render: (a) => (a.ip ? h('code', { class: 'audit-ip' }, a.ip) : '—') },
          ],
        }),
        numberedPager(d, (page) => change({ page }), d.total === 1 ? 'log' : 'logs'),
      ),
  });

  function change(patch) {
    Object.assign(state, patch);
    if (!('page' in patch)) state.page = 1;
    paintTabs();
    replaceQuery('/audit', { ...state, range: state.range === DEFAULT_RANGE ? '' : state.range });
    region.refresh();
  }

  const range = dropdown({ ariaLabel: 'Date range', prefix: 'Date range:', options: RANGES, value: state.range, onChange: (v) => change({ range: v }) });

  const exportBtn = btn('Export CSV', { icon: 'download', onclick: exportCsv });
  async function exportCsv() {
    exportBtn.disabled = true;
    const file = await attempt(() => download('/audit/export', { range: state.range, action: state.action, q: state.q }));
    exportBtn.disabled = false;
    if (file && file !== true) {
      saveFile(file.blob, file.name);
      toast('CSV downloaded');
      region.refresh(); // the export itself is now the newest entry
    }
  }

  const tabs = new Map();
  const tabList = h('div', { class: 'audit-types', role: 'tablist', 'aria-label': 'Entry type' });
  for (const g of GROUPS) {
    const b = h(
      'button',
      { type: 'button', class: 'page-tab', role: 'tab', 'aria-selected': 'false', tabindex: '-1', onclick: () => state.action !== g.value && change({ action: g.value }) },
      icon(g.icon, 16),
      h('span', null, g.label),
    );
    tabs.set(g.value, b);
    tabList.append(b);
  }
  // arrow keys move between tabs (roving tabindex)
  tabList.addEventListener('keydown', (e) => {
    const keys = [...tabs.keys()];
    const at = keys.indexOf(state.action);
    const to = { ArrowRight: at + 1, ArrowLeft: at - 1, Home: 0, End: keys.length - 1 }[e.key];
    if (to === undefined) return;
    e.preventDefault();
    const next = keys[(to + keys.length) % keys.length];
    change({ action: next });
    tabs.get(next).focus();
  });
  function paintTabs() {
    for (const [value, b] of tabs) {
      const on = value === state.action;
      b.setAttribute('aria-selected', String(on));
      b.tabIndex = on ? 0 : -1;
    }
    tabs.get(state.action)?.scrollIntoView?.({ block: 'nearest', inline: 'nearest' });
  }
  paintTabs();

  const search = searchBox({ placeholder: 'Search admin, target or action', value: state.q, onInput: (q) => change({ q }) });

  region.refresh();
  const head = pageHeader({ title: 'Audit log', subtitle: 'A permanent record of what admins did, to whom, and when.', actions: h('div', { class: 'audit-head-actions' }, search, range, exportBtn) });
  head.append(h('div', { class: 'page-tabs' }, tabList));
  const el = h(
    'div',
    null,
    head,
    card({ className: 'card-flush' }, region),
  );
  el.destroy = () => region.dispose();
  return el;
}
