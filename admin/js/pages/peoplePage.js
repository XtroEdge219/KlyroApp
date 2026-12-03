import { get } from '../api.js';
import { asyncRegion, avatar, badge, btn, card, dataTable, emptyState, pageHeader, pager, searchBox, select } from '../components.js';
import { h } from '../dom.js';
import { fmtDate, fmtNum, relTime } from '../format.js';
import { actionMenu } from '../menu.js';
import { replaceQuery } from '../router.js';
import { dash, scoreCell } from './learning.js';
import { copyText } from './userActions.js';
import { closeUserPanel, openUserPanel } from './userPanel.js';
import { planBadge } from './users.js';

const statusBadge = (p) => {
  if (p.suspended) return badge('Suspended', 'danger', 'ban');
  if (!p.emailVerified) return badge('Unverified', 'warn');
  return badge('Active', 'success');
};

const personButton = (p, onOpen) =>
  h(
    'button',
    { type: 'button', class: 'user-cell user-cell-btn', onclick: onOpen },
    avatar(p.name, p.email),
    h('span', { class: 'user-cell-text' }, h('strong', null, p.name || p.email.split('@')[0]), h('span', null, p.email)),
  );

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
      page: Number(query.page) || 1,
    };
    let openId = null;
    const cells = new Map(); // id → its name button, to find the row

    const paintOpen = () => {
      for (const [id, cell] of cells) cell.closest('tr')?.classList.toggle('is-open', id === openId);
    };
    function openPanel(id) {
      openUserPanel({ id, onChanged: () => { region.refresh(); stats.refresh(); }, onClose: () => { openId = null; paintOpen(); } });
      openId = id;
      paintOpen();
    }

    const stats = asyncRegion({
      load: () => get(`${cfg.path}/summary`),
      view: (s) => h('div', { class: 'stat-grid' }, cfg.tiles(s).map(statTile)),
    });

    const filtered = () => Boolean(state.q);
    const region = asyncRegion({
      load: () => get(cfg.path, { ...state }),
      emptyWhen: (d) => d.total === 0,
      empty: () => {
        cells.clear();
        return emptyState({
          iconName: cfg.iconName,
          title: filtered() ? `No ${cfg.noun} match that search` : `No ${cfg.noun} yet`,
          text: filtered() ? 'Try a different name or email.' : cfg.emptyText,
          action: filtered() ? btn('Clear search', { icon: 'x', onclick: () => { search.querySelector('input').value = ''; change({ q: '' }); } }) : null,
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
                      { label: 'Copy email', icon: 'copy', onSelect: () => copyText(p.email, 'Email copied') },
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
      replaceQuery(cfg.path, { q: state.q, sort: state.sort === defaultSort ? '' : state.sort, page: state.page > 1 ? state.page : '' });
      region.refresh();
    }

    const search = searchBox({ placeholder: 'Search name or email', value: state.q, onInput: (q) => change({ q }) });
    const toolbar = h(
      'div',
      { class: 'toolbar' },
      h('span', { class: 'toolbar-spacer' }),
      select(cfg.sorts, state.sort, (sort) => change({ sort }), 'Sort order', { prefix: 'Sort' }),
    );

    stats.refresh();
    region.refresh();
    const el = h(
      'div',
      { class: 'stack-lg' },
      pageHeader({ title: cfg.title, subtitle: cfg.subtitle, actions: [search] }),
      stats,
      card({ className: 'card-flush users-card' }, toolbar, region),
    );
    el.destroy = () => {
      closeUserPanel();
      stats.dispose();
      region.dispose();
    };
    return el;
  };
}
