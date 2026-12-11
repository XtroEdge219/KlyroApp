import { download, get, saveFile } from '../api.js';
import { timeChart } from '../charts.js';
import { asyncRegion, attempt, badge, btn, card, dataTable, emptyState, meter, pageHeader, pager, searchBox, segmented, select, toast } from '../components.js';
import { h } from '../dom.js';
import { filterChips, filterMenu } from '../filters.js';
import { fmtDate, fmtNum, fmtTokens, plural, relTime } from '../format.js';
import { breakdownBar, deltaBadge, metricCard } from '../metrics.js';
import { planFilterOptions } from '../plansStore.js';
import { replaceQuery } from '../router.js';
import { planBadge, userCell } from './users.js';

const ROLES = [{ value: 'student', label: 'Students' }, { value: 'teacher', label: 'Teachers' }];
const RANGES = [{ value: '7', label: 'Last 7 days' }, { value: '30', label: 'Last 30 days' }, { value: '90', label: 'Last 90 days' }];
const SORTS = [
  { value: 'active', label: 'Recently active' },
  { value: 'days', label: 'Most active days' },
  { value: 'ai', label: 'Most AI requests' },
  { value: 'tokens', label: 'Most AI tokens' },
  { value: 'content', label: 'Most content made' },
  { value: 'created', label: 'Newest first' },
];

const PLANS = planFilterOptions(); // refreshed from the plan catalogue each time the page opens
const SIGNINS = [{ value: '', label: 'Any method' }, { value: 'password', label: 'Email & password' }, { value: 'google', label: 'Google' }, { value: 'apple', label: 'Apple' }];
const ACTIVITY = [{ value: '', label: 'Everyone' }, { value: 'active', label: 'Opened the app in this range' }, { value: 'inactive', label: 'Did not open the app in this range' }];
const FIELDS = [
  { key: 'plan', label: 'Plan', options: PLANS },
  { key: 'signin', label: 'Sign-in', options: SIGNINS },
  { key: 'activity', label: 'Activity', options: ACTIVITY },
];
const FILTER_KEYS = FIELDS.map((f) => f.key);

const STUDENT_CONTENT = [['docs', 'doc'], ['flashcards', 'flashcard'], ['attempts', 'test attempt'], ['quizzes', 'saved quiz', 'saved quizzes'], ['questions', 'chat question']];
const TEACHER_CONTENT = [['classes', 'class', 'classes'], ['exams', 'exam'], ['lessonPlans', 'lesson plan'], ['pupils', 'pupil']];

export default function usagePage({ query }) {
  PLANS.splice(0, PLANS.length, ...planFilterOptions());
  const state = {
    role: query.role === 'teacher' ? 'teacher' : 'student',
    days: ['7', '30', '90'].includes(query.days) ? query.days : '30',
    sort: SORTS.some((s) => s.value === query.sort) ? query.sort : 'active',
    q: query.q ?? '',
    page: Number(query.page) || 1,
  };
  for (const f of FIELDS) state[f.key] = f.options.some((o) => o.value === query[f.key]) ? query[f.key] : '';
  const filtered = () => Boolean(state.q || FILTER_KEYS.some((k) => state[k]));
  const noun = () => (state.role === 'teacher' ? 'teachers' : 'students');

  const overview = asyncRegion({ load: () => get('/usage/overview', { days: state.days }), skeleton: 'stats', view: (o) => overviewView(o, state.role) });

  const people = asyncRegion({
    label: 'Loading usage…',
    load: () => get('/usage/users', { ...state }),
    emptyWhen: (d) => d.total === 0,
    empty: () => emptyState({ iconName: 'users', title: filtered() ? 'No one matches those filters' : `No ${noun()} yet`, text: filtered() ? 'Try a different search or clear a filter.' : 'Accounts appear here as people sign up.' }),
    view: (d) => peopleView(d),
  });

  function sync() {
    replaceQuery('/usage', { ...state, role: state.role === 'student' ? '' : state.role, days: state.days === '30' ? '' : state.days, sort: state.sort === 'active' ? '' : state.sort, page: state.page > 1 ? state.page : '' });
  }
  function change(patch) {
    Object.assign(state, patch);
    if (!('page' in patch)) state.page = 1;
    paintFilters();
    sync();
    if ('role' in patch || 'days' in patch) overview.refresh(); // the headline numbers follow role and range
    people.refresh();
  }

  const roleTabs = segmented({ label: 'Show', options: ROLES, value: state.role, onChange: (role) => change({ role }) });
  const range = select(RANGES, state.days, (days) => change({ days }), 'Time range', { prefix: 'Time range:' });
  const exportBtn = btn('Export report', { icon: 'download', onclick: exportReport });
  async function exportReport() {
    exportBtn.disabled = true;
    const file = await attempt(() => download('/usage/export', { ...state, page: undefined }));
    exportBtn.disabled = false;
    if (file && file !== true) {
      saveFile(file.blob, file.name);
      toast('Report downloaded');
    }
  }
  const search = searchBox({ placeholder: 'Search name or email', value: state.q, onInput: (q) => change({ q }) });
  // sort lives in the form too, but is not an applied-filter chip
  const MENU_FIELDS = [...FIELDS, { key: 'sort', label: 'Sort by', options: SORTS }];
  const menu = filterMenu({
    fields: MENU_FIELDS,
    values: () => state,
    onChange: change,
    onClear: () => change({ ...Object.fromEntries(FILTER_KEYS.map((k) => [k, ''])), sort: SORTS[0].value }),
  });
  const chips = filterChips({ fields: FIELDS, values: () => state, onRemove: (key) => change({ [key]: '' }) });
  const clearBtn = btn('Clear all', { variant: 'ghost', size: 'sm', icon: 'x', onclick: () => {
    search.querySelector('input').value = '';
    change({ q: '', ...Object.fromEntries(FILTER_KEYS.map((k) => [k, ''])), sort: SORTS[0].value });
  } });
  const tableFilters = h('div', { class: 'toolbar' }, search, menu.el, clearBtn);
  function paintFilters() {
    menu.sync();
    chips.sync();
    chips.el.hidden = !chips.el.childElementCount;
    clearBtn.hidden = !filtered();
  }
  paintFilters();

  overview.refresh();
  people.refresh();
  const el = h(
    'div',
    { class: 'stack-lg' },
    pageHeader({
      title: 'Usage',
      subtitle: 'How much students and teachers use the app and the AI. A day counts when someone opens the app.',
      actions: h('div', { class: 'usage-head-actions' }, roleTabs, range, exportBtn),
    }),
    overview,
    h('section', { class: 'stack' }, h('h2', { class: 'section-title' }, 'Per person'), tableFilters, chips.el, card({ className: 'card-flush' }, people)),
  );
  el.destroy = () => {
    menu.destroy();
    overview.dispose();
    people.dispose();
  };
  return el;

  function peopleView(d) {
    const student = d.role === 'student';
    const contentCols = student ? STUDENT_CONTENT : TEACHER_CONTENT;
    return h(
      'div',
      null,
      dataTable({
        caption: `${noun()} usage`,
        rows: d.items,
        rowHref: (r) => `#/users/${r.id}`,
        columns: [
          { label: 'Person', render: userCell },
          { label: 'Plan', render: (r) => planBadge(r.plan) },
          { label: 'Last active', render: (r) => h('span', { title: r.lastActiveAt ?? '' }, r.lastActiveAt ? relTime(r.lastActiveAt) : 'Never') },
          { label: `Days active (of ${d.days})`, render: (r) => h('div', { class: 'usage-cell' }, h('span', null, fmtNum(r.activeDays)), meter(r.activeDays, d.days, { label: `${r.email} active days` })), className: 'usage-col' },
          {
            label: 'AI',
            render: (r) =>
              h(
                'div',
                { class: 'usage-cell' },
                h('span', null, `${fmtNum(r.ai.quiz)} / ${fmtNum(r.ai.quizLimit)} quizzes & sets`),
                h('small', { class: 'cell-sub' }, `${fmtNum(r.ai.chat)} chat · ${fmtTokens(r.ai.tokens)} tokens`),
                r.aiBlocked ? badge('AI blocked', 'warn', 'ban') : null,
              ),
          },
          {
            label: student ? 'Study content' : 'Teaching content',
            render: (r) => {
              const parts = contentCols.filter(([k]) => r.content[k] > 0).map(([k, one, many]) => plural(r.content[k], one, many));
              return parts.length ? h('span', { class: 'cell-wrap' }, parts.join(' · ')) : h('span', { class: 'muted' }, 'Nothing yet');
            },
          },
        ],
      }),
      pager(d, (page) => change({ page }), 'people'),
    );
  }
}

const sum = (rows, key) => rows.reduce((a, r) => a + r[key], 0);

function overviewView(o, role) {
  const teacher = role === 'teacher';
  const mine = teacher ? o.teachers : o.students;
  const who = teacher ? 'teachers' : 'students';
  const one = who.slice(0, -1);
  const range = `last ${o.days} days`;
  const tracking = o.trackingSince ? `Activity is counted from ${fmtDate(o.trackingSince)}.` : 'No activity has been counted yet.';
  const c = mine.content;
  // the daily series covers twice the range: the older half is what the change badges compare with
  const now = mine.series.slice(-o.days);
  const before = mine.series.slice(0, -o.days);
  const vs = `Compared with the ${o.days} days before`;
  const change = (key, current) => deltaBadge(sum(now, key), sum(before, key), vs);
  const pct = mine.total ? Math.round((mine.active.week / mine.total) * 100) : 0;

  const made = teacher
    ? { label: 'Exams & Lesson Plans', value: c.exams + c.lesson_plans, subs: [`${plural(c.exams, 'exam')} · ${plural(c.lesson_plans, 'lesson plan')} · ${plural(c.classes, 'class', 'classes')}`] }
    : { label: 'Tests & Quizzes', value: c.attempts, subs: [`${plural(c.attempts, 'test')} taken · ${plural(c.quizzes, 'quiz', 'quizzes')} saved · ${plural(c.docs, 'doc')} added`] };
  const cards = [
    metricCard({ label: 'Active today', value: fmtNum(mine.active.day), delta: change('active'), subs: [`of ${plural(mine.total, one)}`], points: now.map((r) => r.active), pointsLabel: `${who} who opened the app each day, ${range}`, color: 'var(--series-1)' }),
    metricCard({ label: 'Active in 7 days', value: fmtNum(mine.active.week), subs: [`${pct}% of ${who}`, `${fmtNum(mine.joined)} joined in the ${range}`], points: now.map((r) => r.week), pointsLabel: `${who} active in the 7 days up to each day, ${range}`, color: 'var(--series-3)' }),
    metricCard({ ...made, value: fmtNum(made.value), delta: change('made'), points: now.map((r) => r.made), pointsLabel: `${made.label} per day, ${range}`, color: 'var(--series-4)' }),
    metricCard({
      label: 'AI & Chat Activity',
      value: fmtNum(mine.ai.quiz + mine.ai.chat),
      delta: change('ai'),
      subs: [`${fmtNum(mine.ai.quiz)} quizzes & sets · ${fmtNum(mine.ai.chat)} chat`, `${fmtTokens(mine.ai.tokens)} tokens · ${plural(mine.ai.users, 'person', 'people')}${mine.ai.errors ? ` · ${fmtNum(mine.ai.errors)} failed` : ''}`],
      points: now.map((r) => r.ai),
      pointsLabel: `AI requests per day, ${range}`,
      color: 'var(--series-2)',
    }),
  ];
  const parts = teacher
    ? [['Exams made', c.exams, 'var(--series-3)'], ['Lesson plans', c.lesson_plans, 'var(--series-4)'], ['Classes created', c.classes, 'var(--series-1)'], ['Pupils enrolled', c.enrolments, 'var(--series-5)']]
    : [['Tests taken', c.attempts, 'var(--series-3)'], ['Library docs added', c.docs, 'var(--series-4)'], ['Chat questions', c.questions, 'var(--series-1)'], ['Flashcards made', c.flashcards, 'var(--series-5)'], ['Quizzes saved', c.quizzes, 'var(--series-2)']];

  return h(
    'div',
    { class: 'stack-lg' },
    h('div', { class: 'stat-grid' }, cards),
    h(
      'div',
      { class: 'usage-grid' },
      card(
        { title: 'People opening the app', collapsible: 'usage-people', subtitle: `Per day, ${range} (UTC). ${tracking}` },
        timeChart({
          days: o.activeByDay,
          series: [{ key: 'students', label: 'Students', color: 'var(--series-1)' }, { key: 'teachers', label: 'Teachers', color: 'var(--series-2)' }],
          ariaLabel: `Students and teachers who opened the app each day over the ${range}`,
          totalLabel: 'Everyone',
        }),
      ),
      card(
        { title: 'Activity Breakdown', collapsible: 'usage-breakdown', subtitle: `What ${who} made, ${range}` },
        breakdownBar(parts.map(([label, value, color]) => ({ label, value, color })), { empty: `Nothing made in the ${range}` }),
      ),
    ),
  );
}
