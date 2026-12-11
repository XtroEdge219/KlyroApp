import { get, post } from '../api.js';
import { asyncRegion, avatar, badge, btn, card, dataTable, emptyState, formDialog, pageHeader, pager, searchBox, toast } from '../components.js';
import { isDay, today } from '../datepicker.js';
import { h } from '../dom.js';
import { filterChips, filterMenu } from '../filters.js';
import { fmtDate, fmtNum, relTime } from '../format.js';
import { actionMenu } from '../menu.js';
import { planFilterOptions } from '../plansStore.js';
import { replaceQuery } from '../router.js';
import { dash, scoreCell } from './learning.js';
import { changePlanFor, copyText, deleteUser, reinstateUser, sendPasswordReset, suspendUser } from './userActions.js';
import { closeUserPanel, openUserPanel } from './userPanel.js';
import { planBadge } from './users.js';

const statusBadge = (p) => {
  if (p.suspended) return badge('Suspended', 'danger', 'ban');
  if (!p.emailVerified) return badge('Unverified', 'warn');
  if (p.aiBlocked) return badge('AI blocked', 'warn', 'sparkles');
  return badge('Active', 'success');
};

const STATUSES = [{ value: '', label: 'Any status' }, { value: 'active', label: 'Active' }, { value: 'unverified', label: 'Unverified' }, { value: 'suspended', label: 'Suspended' }, { value: 'ai_blocked', label: 'AI blocked' }];

const personButton = (p, onOpen) =>
  h(
    'button',
    { type: 'button', class: 'user-cell user-cell-btn', onclick: onOpen },
    avatar(p.name, p.email),
    h('span', { class: 'user-cell-text' }, h('strong', null, p.name || p.email.split('@')[0]), h('span', null, p.email)),
  );

/** A real, not-future YYYY-MM-DD from the address bar, or '' */
const validDay = (v) => (isDay(v) && v <= today() ? v : '');

const num = (n) => h('span', { class: 'num-cell' }, fmtNum(n));
const count = (n) => (n ? num(n) : dash());

const SHARED = {
  student: {
    path: '/students',
    title: 'Students',
    subtitle: 'Learners and how they are doing: tests taken, average score and what they study with.',
    noun: 'students',
    iconName: 'cap',
    sorts: [
      { value: 'active', label: 'Recently active' },
      { value: 'score', label: 'Highest average score' },
      { value: 'attempts', label: 'Most tests taken' },
      { value: 'created', label: 'Newest first' },
      { value: 'name', label: 'Name A–Z' },
    ],
    tiles: (s) => [
      { label: 'Students', value: s.total, pill: s.newWeek ? `+${fmtNum(s.newWeek)} this week` : 'All accounts', variant: 'success' },
      { label: 'Active this week', value: s.activeWeek, pill: pct(s.activeWeek, s.total), variant: 'success' },
      { label: 'Tests taken', value: s.attempts, pill: s.avgPercent == null ? 'No scores yet' : `${s.avgPercent}% average`, variant: 'info' },
      { label: 'In a class', value: s.inClass, pill: pct(s.inClass, s.total), variant: 'warn' },
    ],
    columns: [
      { label: 'Tests', render: (p) => count(p.attempts) },
      { label: 'Avg score', render: (p) => scoreCell(p.avgPercent) },
      { label: 'Materials', render: (p) => count(p.docs) },
      { label: 'Flashcards', render: (p) => count(p.flashcards) },
      { label: 'Classes', render: (p) => count(p.classes) },
    ],
    emptyText: 'Students appear here as they sign up.',
  },
  teacher: {
    path: '/teachers',
    title: 'Teachers',
    subtitle: 'Educators and what they run: classes, enrolled students, exams and lesson plans.',
    noun: 'teachers',
    iconName: 'users',
    sorts: [
      { value: 'active', label: 'Recently active' },
      { value: 'students', label: 'Most students' },
      { value: 'classes', label: 'Most classes' },
      { value: 'created', label: 'Newest first' },
      { value: 'name', label: 'Name A–Z' },
    ],
    tiles: (s) => [
      { label: 'Teachers', value: s.total, pill: s.newWeek ? `+${fmtNum(s.newWeek)} this week` : 'All accounts', variant: 'success' },
      { label: 'Active this week', value: s.activeWeek, pill: pct(s.activeWeek, s.total), variant: 'success' },
      { label: 'Classes', value: s.classes, pill: `${fmtNum(s.withClasses)} teaching`, variant: 'info' },
      { label: 'Students enrolled', value: s.students, pill: `${fmtNum(s.exams)} exams`, variant: 'warn' },
    ],
    columns: [
      { label: 'Classes', render: (p) => count(p.classes) },
      { label: 'Students', render: (p) => count(p.students) },
      { label: 'Exams', render: (p) => count(p.exams) },
      { label: 'Lesson plans', render: (p) => count(p.lessons) },
    ],
    emptyText: 'Teachers appear here as they sign up.',
  },
};

function pct(n, total) {
  return `${total ? Math.round((n / total) * 100) : 0}%`;
}

function statTile({ label, value, pill, variant }) {
  return h(
    'div',
    { class: 'stat' },
    h('span', { class: 'stat-top' }, h('span', { class: 'stat-label' }, label), badge(pill, variant)),
    h('span', { class: 'stat-value' }, fmtNum(value)),
  );
}

/** Students and Teachers share one layout: headline tiles, a searchable sortable table, and the user side panel. */
export default function peoplePage(role) {
  const cfg = SHARED[role];
  return function page({ query }) {
    const defaultSort = cfg.sorts[0].value;
    const state = {
      q: query.q ?? '',
      sort: cfg.sorts.some((s) => s.value === query.sort) ? query.sort : defaultSort,
      status: STATUSES.some((o) => o.value === query.status) ? query.status : '',
      plan: planFilterOptions().some((o) => o.value === query.plan) ? query.plan : '',
      from: validDay(query.from),
      to: validDay(query.to),
      page: Number(query.page) || 1,
    };
    // a hand-edited address cannot make an empty range
    if (state.from && state.to && state.from > state.to) [state.from, state.to] = [state.to, state.from];
    let openId = null;
    const cells = new Map(); // id → its name button, to find the row

    const paintOpen = () => {
      for (const [id, cell] of cells) cell.closest('tr')?.classList.toggle('is-open', id === openId);
    };
    function openPanel(id) {
      openUserPanel({ id, onChanged: reload, onDeleted: () => removed(id), onClose: () => { openId = null; paintOpen(); } });
      openId = id;
      paintOpen();
    }

    const reload = () => {
      region.refresh();
      stats.refresh();
    };
    // After a delete: close its panel and reload; a now-empty last page steps back one.
    const removed = (id) => {
      if (openId === id) closeUserPanel();
      const rows = cells.size;
      if (rows === 1 && state.page > 1) change({ page: state.page - 1 });
      else region.refresh();
      stats.refresh();
    };

    const stats = asyncRegion({
      load: () => get(`${cfg.path}/summary`),
      skeleton: 'stats',
      view: (s) => h('div', { class: 'stat-grid' }, cfg.tiles(s).map(statTile)),
    });

    const filtered = () => Boolean(state.q || state.status || state.plan || state.from || state.to);
    const region = asyncRegion({
      load: () => get(cfg.path, { ...state }),
      label: `Loading ${cfg.noun}…`,
      emptyWhen: (d) => d.total === 0,
      empty: () => {
        cells.clear();
        return emptyState({
          iconName: cfg.iconName,
          title: filtered() ? `No ${cfg.noun} match those filters` : `No ${cfg.noun} yet`,
          text: filtered() ? 'Try a different search or clear a filter.' : cfg.emptyText,
          action: filtered() ? btn('Clear filters', { icon: 'x', onclick: () => { search.querySelector('input').value = ''; change({ q: '', status: '', plan: '', from: '', to: '' }); } }) : null,
        });
      },
      view: (d) => {
        cells.clear();
        const node = h(
          'div',
          null,
          dataTable({
            caption: cfg.title,
            rows: d.items,
            onRowClick: (p) => openPanel(p.id),
            columns: [
              { label: cfg.title.slice(0, -1), className: 'user-col', render: (p) => {
                  const cell = personButton(p, () => openPanel(p.id));
                  cells.set(p.id, cell);
                  return cell;
                },
              },
              ...cfg.columns,
              { label: 'Plan', render: (p) => planBadge(p.plan) },
              { label: 'Status', render: (p) => statusBadge(p) },
              { label: 'Joined', render: (p) => h('span', { class: 'cell-date' }, fmtDate(p.createdAt), h('small', null, relTime(p.createdAt))) },
              { label: 'Last active', render: (p) => h('span', { title: p.lastActiveAt ?? '' }, p.lastActiveAt ? relTime(p.lastActiveAt) : 'Never') },
              {
                label: 'Actions',
                className: 'actions',
                render: (p) =>
                  actionMenu({
                    label: `Actions for ${p.email}`,
                    items: [
                      { label: 'View details', icon: 'eye', onSelect: () => openPanel(p.id) },
                      { label: 'Open full profile', icon: 'external', onSelect: () => { location.hash = `#/users/${p.id}`; } },
                      { label: 'Change plan', icon: 'gift', onSelect: () => changePlanFor({ id: p.id, email: p.email }).then((ok) => ok && reload()) },
                      { label: 'Reset password', icon: 'key', disabled: !p.emailVerified, onSelect: () => sendPasswordReset({ id: p.id, email: p.email }) },
                      'separator',
                      { label: 'Copy email', icon: 'copy', onSelect: () => copyText(p.email, 'Email copied') },
                      'separator',
                      p.suspended
                        ? { label: 'Reinstate account', icon: 'shield', onSelect: () => reinstateUser({ id: p.id, email: p.email }).then((ok) => ok && reload()) }
                        : { label: 'Suspend account', icon: 'ban', danger: true, onSelect: () => suspendUser({ id: p.id, email: p.email }).then((ok) => ok && reload()) },
                      { label: 'Delete account', icon: 'trash', danger: true, onSelect: () => deleteUser({ id: p.id, email: p.email, role }).then((ok) => ok && removed(p.id)) },
                    ],
                  }),
              },
            ],
          }),
          pager(d, (page) => change({ page }), cfg.noun),
        );
        queueMicrotask(paintOpen);
        return node;
      },
    });

    function change(patch) {
      Object.assign(state, patch);
      if (!('page' in patch)) state.page = 1;
      paintFilters();
      replaceQuery(cfg.path, { q: state.q, status: state.status, plan: state.plan, from: state.from, to: state.to, sort: state.sort === defaultSort ? '' : state.sort, page: state.page > 1 ? state.page : '' });
      region.refresh();
    }

    const search = searchBox({ placeholder: 'Search name or email', value: state.q, onInput: (q) => change({ q }) });
    const FIELDS = [
      { key: 'status', label: 'Status', options: STATUSES },
      { key: 'plan', label: 'Plan', options: planFilterOptions() },
      { key: 'from', label: 'Joined from', type: 'date', pairMax: 'to' },
      { key: 'to', label: 'Joined to', type: 'date', pairMin: 'from' },
    ];
    const CLEARED = { status: '', plan: '', from: '', to: '' };
    // sort lives in the form too, but is not an applied-filter chip
    const MENU_FIELDS = [...FIELDS, { key: 'sort', label: 'Sort by', options: cfg.sorts }];
    const menu = filterMenu({ fields: MENU_FIELDS, values: () => state, onChange: change, onClear: () => change({ ...CLEARED, sort: defaultSort }) });
    const chips = filterChips({ fields: FIELDS, values: () => state, onRemove: (key) => change({ [key]: '' }) });
    const clearBtn = btn('Clear all', { variant: 'ghost', size: 'sm', icon: 'x', onclick: () => {
      search.querySelector('input').value = '';
      change({ q: '', ...CLEARED, sort: defaultSort });
    } });
    const filters = h('div', { class: 'page-filters' }, search, menu.el, clearBtn);
    function paintFilters() {
      menu.sync();
      chips.sync();
      clearBtn.hidden = !filtered();
    }
    paintFilters();

    async function invite() {
      let sent = true;
      let email = '';
      const ok = await formDialog({
        title: `Invite a ${role}`,
        description: 'We email them an invitation. Their account is created when they sign up in the app with that address.',
        fields: [{ name: 'email', label: 'Email', type: 'email', required: true, placeholder: 'name@school.edu', autocomplete: 'off', maxlength: 254 }],
        submitLabel: 'Send invitation',
        onSubmit: async (v) => {
          email = v.email.trim();
          sent = (await post('/users/invite', { email, role })).delivered;
        },
      });
      if (ok) toast(sent ? `Invitation sent to ${email}` : `Invitation logged for ${email}. This server has no email set up, so nothing was sent.`);
    }

    stats.refresh();
    region.refresh();
    const el = h(
      'div',
      { class: 'stack-lg' },
      pageHeader({ title: cfg.title, subtitle: cfg.subtitle, actions: [filters, btn(`Invite ${role}`, { variant: 'primary', icon: 'userPlus', onclick: invite })] }),
      stats,
      card({ className: 'card-flush users-card' }, chips.el, region),
    );
    el.destroy = () => {
      closeUserPanel();
      menu.destroy();
      stats.dispose();
      region.dispose();
    };
    return el;
  };
}
