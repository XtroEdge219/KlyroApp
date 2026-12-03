import { download, get, post } from '../api.js';
import { asyncRegion, attempt, avatar, badge, btn, card, dataTable, emptyState, formDialog, pageHeader, pager, searchBox, select, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { filterChips, filterMenu } from '../filters.js';
import { fmtDate, fmtNum, PLAN_LABEL, relTime, ROLE_LABEL } from '../format.js';
import { activePaidPlans, planFilterOptions } from '../plansStore.js';
import { actionMenu } from '../menu.js';
import { replaceQuery } from '../router.js';
import { changePlanFor, copyText, reinstateUser, sendPasswordReset, suspendUser } from './userActions.js';
import { closeUserPanel, openUserPanel } from './userPanel.js';

export const planBadge = (plan) => badge(PLAN_LABEL[plan] ?? plan, { free: 'neutral', trial: 'info', pro: 'success', max: 'warn' }[plan] ?? 'brand');

export function statusBadges(u) {
  const out = [];
  if (u.suspended) out.push(badge('Suspended', 'danger', 'ban'));
  if (!u.emailVerified) out.push(badge('Unverified', 'warn'));
  if (u.aiBlocked) out.push(badge('AI blocked', 'warn', 'sparkles'));
  if (!out.length) out.push(badge('Active', 'success'));
  return h('span', { class: 'badge-row' }, out);
}

export const userCell = (u) =>
  h('a', { class: 'user-cell', href: `#/users/${u.id}` }, avatar(u.name, u.email), h('span', { class: 'user-cell-text' }, h('strong', null, u.name || u.email.split('@')[0]), h('span', null, u.email)));

const ROLES = [{ value: '', label: 'All roles' }, { value: 'student', label: 'Students' }, { value: 'teacher', label: 'Teachers' }];
const PLANS = planFilterOptions(); // refreshed from the plan catalogue each time the page opens
const STATUSES = [{ value: '', label: 'Any status' }, { value: 'active', label: 'Active' }, { value: 'unverified', label: 'Unverified' }, { value: 'suspended', label: 'Suspended' }, { value: 'ai_blocked', label: 'AI blocked' }];
const SIGNINS = [{ value: '', label: 'Any method' }, { value: 'password', label: 'Email & password' }, { value: 'google', label: 'Google' }, { value: 'apple', label: 'Apple' }];
const JOINED = [{ value: '', label: 'Any time' }, { value: '7d', label: 'Last 7 days' }, { value: '30d', label: 'Last 30 days' }, { value: '90d', label: 'Last 90 days' }];
const ACTIVE = [{ value: '', label: 'Any time' }, { value: 'today', label: 'Today' }, { value: '7d', label: 'Last 7 days' }, { value: '30d', label: 'Last 30 days' }, { value: 'never', label: 'Never opened the app' }];
const SORTS = [{ value: 'created', label: 'Newest first' }, { value: 'active', label: 'Recently active' }, { value: 'name', label: 'Name A–Z' }];

const FIELDS = [
  { key: 'role', label: 'Role', options: ROLES },
  { key: 'plan', label: 'Plan', options: PLANS },
  { key: 'status', label: 'Status', options: STATUSES },
  { key: 'signin', label: 'Sign-in', options: SIGNINS },
  { key: 'joined', label: 'Joined', options: JOINED },
  { key: 'active', label: 'Last active', options: ACTIVE },
];
const FILTER_KEYS = FIELDS.map((f) => f.key);

// Quick filters: each one sets status and plan together, so exactly one (or none) is highlighted.
const QUICK = [
  { key: 'all', label: 'All', set: { status: '', plan: '' } },
  { key: 'active', label: 'Active', set: { status: 'active', plan: '' } },
  { key: 'unverified', label: 'Unverified', set: { status: 'unverified', plan: '' } },
  { key: 'top', label: 'Max Plan', set: { status: '', plan: 'max' } },
];

/** The plan the last tile and quick filter follow: the highest-ranked paid plan on sale (Max, until another is added). */
const topPlan = () => activePaidPlans().at(-1) ?? { id: 'max', name: 'Max' };

function syncPlans() {
  PLANS.splice(0, PLANS.length, ...planFilterOptions());
  const top = topPlan();
  Object.assign(QUICK.find((q) => q.key === 'top'), { label: `${top.name} Plan`, set: { status: '', plan: top.id } });
}

const userButton = (u, onOpen) =>
  h(
    'button',
    { type: 'button', class: 'user-cell user-cell-btn', onclick: onOpen },
    avatar(u.name, u.email),
    h('span', { class: 'user-cell-text' }, h('strong', null, u.name || u.email.split('@')[0]), h('span', null, u.email)),
  );

function statTile({ label, value, pill, variant, onclick }) {
  return h(
    'button',
    { type: 'button', class: 'stat stat-link stat-btn', onclick },
    h('span', { class: 'stat-top' }, h('span', { class: 'stat-label' }, label), badge(pill, variant)),
    h('span', { class: 'stat-value' }, fmtNum(value)),
  );
}

export default function usersPage({ query }) {
  syncPlans();
  const state = { q: query.q ?? '', sort: query.sort ?? 'created', page: Number(query.page) || 1 };
  for (const k of FILTER_KEYS) state[k] = FIELDS.find((f) => f.key === k).options.some((o) => o.value === query[k]) ? query[k] : '';
  const filtered = () => Boolean(state.q || FILTER_KEYS.some((k) => state[k]));
  const quickOf = () => QUICK.find((q) => q.set.status === state.status && q.set.plan === state.plan)?.key ?? null;

  const selected = new Set(); // ids ticked on the current page
  const boxes = new Map(); // id → checkbox of the rendered rows
  let headBox = null;
  let openId = null; // whose side panel is showing

  const reloadAll = () => {
    region.refresh();
    stats.refresh();
  };

  // ───── headline numbers (whole user base) ─────
  const stats = asyncRegion({
    load: () => get('/users/summary'),
    view: (s) => {
      const pct = (n) => `${s.total ? Math.round((n / s.total) * 100) : 0}%`;
      const show = (key) => () => change({ ...QUICK.find((q) => q.key === key).set });
      const top = topPlan();
      const topCount = s.byPlan?.[top.id] ?? s[top.id] ?? 0;
      return h(
        'div',
        { class: 'stat-grid' },
        statTile({ label: 'Total Users', value: s.total, pill: s.newWeek ? `+${fmtNum(s.newWeek)} this week` : 'All accounts', variant: 'success', onclick: show('all') }),
        statTile({ label: 'Active', value: s.active, pill: pct(s.active), variant: 'success', onclick: show('active') }),
        statTile({ label: 'Unverified', value: s.unverified, pill: pct(s.unverified), variant: 'warn', onclick: show('unverified') }),
        statTile({ label: `${top.name} Plan`, value: topCount, pill: pct(topCount), variant: 'warn', onclick: show('top') }),
      );
    },
  });

  // ───── side panel + row actions ─────
  function openPanel(id) {
    openUserPanel({ id, onChanged: reloadAll, onClose: () => { openId = null; paintOpen(); } });
    openId = id;
    paintOpen();
  }
  function paintOpen() {
    for (const [id, box] of boxes) box.closest('tr')?.classList.toggle('is-open', id === openId);
  }
  const rowMenu = (u) => {
    const target = { id: u.id, email: u.email };
    return actionMenu({
      label: `Actions for ${u.email}`,
      items: [
        { label: 'View details', icon: 'eye', onSelect: () => openPanel(u.id) },
        { label: 'Open full profile', icon: 'external', onSelect: () => { location.hash = `#/users/${u.id}`; } },
        { label: 'Change plan', icon: 'gift', onSelect: () => changePlanFor(target).then((ok) => ok && reloadAll()) },
        { label: 'Reset password', icon: 'key', disabled: !u.emailVerified, onSelect: () => sendPasswordReset(target) },
        'separator',
        { label: 'Copy email', icon: 'copy', onSelect: () => copyText(u.email, 'Email copied') },
        { label: 'Copy user ID', icon: 'copy', onSelect: () => copyText(u.id, 'User ID copied') },
        'separator',
        u.suspended
          ? { label: 'Reinstate account', icon: 'shield', onSelect: () => reinstateUser(target).then((ok) => ok && reloadAll()) }
          : { label: 'Suspend account', icon: 'ban', danger: true, onSelect: () => suspendUser(target).then((ok) => ok && reloadAll()) },
      ],
    });
  };

  // ───── selection ─────
  const selCount = h('strong');
  const selBar = h(
    'div',
    { class: 'selection-bar', role: 'status', hidden: true },
    selCount,
    h('span', { class: 'toolbar-spacer' }),
    btn('Export selected', { size: 'sm', icon: 'download', onclick: (e) => busy(e.currentTarget, () => exportCsv([...selected])) }),
    btn('Clear', { size: 'sm', variant: 'ghost', onclick: () => { selected.clear(); paintSelection(); } }),
  );
  function paintSelection() {
    const n = selected.size;
    selBar.hidden = n === 0;
    selCount.textContent = `${fmtNum(n)} selected`;
    for (const [id, box] of boxes) {
      box.checked = selected.has(id);
      box.closest('tr')?.classList.toggle('is-checked', box.checked);
    }
    if (headBox) {
      headBox.checked = n > 0 && n === boxes.size;
      headBox.indeterminate = n > 0 && n < boxes.size;
    }
  }

  // ───── list ─────
  const region = asyncRegion({
    load: () => get('/users', { ...state }),
    emptyWhen: (d) => d.total === 0,
    empty: () => {
      boxes.clear();
      headBox = null;
      return emptyState({
        iconName: 'users',
        title: filtered() ? 'No one matches those filters' : 'No users yet',
        text: filtered() ? 'Try a different search or clear a filter.' : 'Accounts appear here as people sign up.',
        action: filtered() ? btn('Clear filters', { icon: 'x', onclick: clearAll }) : null,
      });
    },
    view: (d) => {
      boxes.clear();
      headBox = h('input', {
        type: 'checkbox', class: 'row-check', 'aria-label': 'Select all users on this page',
        onchange: (e) => {
          selected.clear();
          if (e.target.checked) for (const id of boxes.keys()) selected.add(id);
          paintSelection();
        },
      });
      const node = h(
        'div',
        null,
        dataTable({
          caption: 'Users',
          rows: d.items,
          onRowClick: (u) => openPanel(u.id),
          columns: [
            {
              label: 'Select',
              header: headBox,
              className: 'check-col',
              render: (u) => {
                const box = h('input', {
                  type: 'checkbox', class: 'row-check', 'aria-label': `Select ${u.email}`,
                  onchange: (e) => {
                    if (e.target.checked) selected.add(u.id);
                    else selected.delete(u.id);
                    paintSelection();
                  },
                });
                boxes.set(u.id, box);
                return box;
              },
            },
            { label: 'User', className: 'user-col', render: (u) => userButton(u, () => openPanel(u.id)) },
            { label: 'Role', render: (u) => h('span', { class: 'role-chip' }, icon(u.role === 'teacher' ? 'users' : 'cap', 16), ROLE_LABEL[u.role] ?? u.role) },
            { label: 'Plan', render: (u) => planBadge(u.plan) },
            { label: 'Status', render: statusBadges },
            { label: 'Joined', render: (u) => h('span', { class: 'cell-date' }, fmtDate(u.createdAt), h('small', null, relTime(u.createdAt))) },
            { label: 'Last active', render: (u) => h('span', { title: u.lastActiveAt ?? '' }, u.lastActiveAt ? relTime(u.lastActiveAt) : 'Never') },
            { label: 'Actions', className: 'actions', render: rowMenu },
          ],
        }),
        pager(d, (page) => change({ page }), 'users'),
      );
      queueMicrotask(() => {
        paintSelection();
        paintOpen();
      });
      return node;
    },
  });

  function change(patch) {
    Object.assign(state, patch);
    if (!('page' in patch)) state.page = 1;
    selected.clear();
    paintFilters();
    replaceQuery('/users', Object.fromEntries(Object.entries(state).map(([k, v]) => [k, k === 'sort' && v === 'created' ? '' : v])));
    region.refresh();
  }

  // ───── toolbar ─────
  const search = searchBox({ placeholder: 'Search name, email or ID', value: state.q, onInput: (q) => change({ q }) });
  const menu = filterMenu({
    fields: FIELDS,
    values: () => state,
    onChange: change,
    onClear: () => change(Object.fromEntries(FILTER_KEYS.map((k) => [k, '']))),
  });
  const chips = filterChips({ fields: FIELDS, values: () => state, onRemove: (key) => change({ [key]: '' }) });
  function clearAll() {
    search.querySelector('input').value = '';
    change({ q: '', ...Object.fromEntries(FILTER_KEYS.map((k) => [k, ''])) });
  }
  const clearBtn = btn('Clear all', { variant: 'ghost', size: 'sm', icon: 'x', onclick: clearAll });
  const pills = QUICK.map((q) => h('button', { type: 'button', class: 'pill', 'data-key': q.key, onclick: () => change({ ...q.set }) }, q.label));
  function paintFilters() {
    menu.sync();
    chips.sync();
    chips.el.hidden = !chips.el.childElementCount;
    clearBtn.hidden = !filtered();
    const on = quickOf();
    for (const p of pills) p.setAttribute('aria-pressed', String(p.dataset.key === on));
  }
  paintFilters();
  const toolbar = h(
    'div',
    { class: 'toolbar' },
    h('div', { class: 'pills', role: 'group', 'aria-label': 'Quick filters' }, pills),
    clearBtn,
    h('span', { class: 'toolbar-spacer' }),
    select(SORTS, state.sort, (sort) => change({ sort }), 'Sort order', { prefix: 'Sort' }),
  );

  // ───── header actions ─────
  async function busy(button, fn) {
    button.disabled = true;
    try {
      await attempt(fn);
    } finally {
      button.disabled = false;
    }
  }
  async function exportCsv(ids) {
    const filters = { q: state.q, sort: state.sort, ...Object.fromEntries(FILTER_KEYS.map((k) => [k, state[k]])) };
    const { blob, name } = await download('/users/export', { ...filters, ids: ids?.join(',') });
    const url = URL.createObjectURL(blob);
    const a = h('a', { href: url, download: name });
    document.body.append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 2000);
    toast(ids ? `Exported ${fmtNum(ids.length)} selected` : 'CSV downloaded');
  }
  async function invite() {
    let sent = true;
    let email = '';
    const ok = await formDialog({
      title: 'Invite a user',
      description: 'We email them an invitation. Their account is created when they sign up in the app with that address.',
      fields: [
        { name: 'email', label: 'Email', type: 'email', required: true, placeholder: 'name@school.edu', autocomplete: 'off', maxlength: 254 },
        { name: 'role', label: 'Role', type: 'select', required: true, value: 'student', options: [{ value: 'student', label: 'Student' }, { value: 'teacher', label: 'Teacher' }] },
      ],
      submitLabel: 'Send invitation',
      onSubmit: async (v) => {
        email = v.email.trim();
        sent = (await post('/users/invite', { email, role: v.role })).delivered;
      },
    });
    if (ok) toast(sent ? `Invitation sent to ${email}` : `Invitation logged for ${email}. This server has no email set up, so nothing was sent.`);
  }
  const exportBtn = btn('Export CSV', { icon: 'download', onclick: (e) => busy(e.currentTarget, () => exportCsv()) });
  const actions = [search, menu.el, btn('Invite user', { variant: 'primary', icon: 'userPlus', onclick: invite }), exportBtn];

  stats.refresh();
  region.refresh();
  const el = h(
    'div',
    { class: 'stack-lg' },
    pageHeader({ title: 'Users', subtitle: 'Every student and teacher account.', actions }),
    stats,
    card({ className: 'card-flush users-card' }, toolbar, chips.el, selBar, region),
  );
  el.destroy = () => {
    closeUserPanel();
    menu.destroy();
    stats.dispose();
    region.dispose();
  };
  return el;
}
