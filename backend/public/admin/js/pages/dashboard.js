import { download, get, post, saveFile } from '../api.js';
import { timeChart } from '../charts.js';
import { asyncRegion, attempt, badge, btn, card, link, pageHeader, segmented, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { actionLabel, actionTone, fmtMs, fmtNum, fmtUsd, pct, plural, PLAN_LABEL, relTime } from '../format.js';
import { deltaBadge, sparkline } from '../metrics.js';
import { ensurePlans } from '../plansStore.js';
import { replaceQuery } from '../router.js';
import { grantPlanDialog } from './planDialog.js';

const RANGES = [
  { value: '7', label: '7d' },
  { value: '30', label: '30d' },
  { value: '90', label: '90d' },
];
const AUTO_REFRESH_MS = 60_000;
// Paid plans take these in rank order; free and trial have their own colours in the stylesheet.
const PAID_COLORS = ['var(--brand)', 'var(--series-4)', 'var(--series-5)', 'var(--series-3)'];

const clock = (d = new Date()) => d.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });

// ───────── Headline numbers ─────────

function kpi({ label, iconName, value, sub, points, pointsLabel, color, href }) {
  const spark = sparkline(points, pointsLabel);
  spark.style.setProperty('--spark', color);
  return h(
    'a',
    { class: 'stat stat-link kpi', href },
    h('div', { class: 'kpi-top' }, h('span', { class: 'stat-label' }, label), h('span', { class: 'kpi-icon' }, icon(iconName, 18))),
    h('span', { class: 'stat-value' }, value),
    h('div', { class: 'kpi-foot' }, h('span', { class: 'stat-sub' }, sub), spark),
  );
}

function headline(s) {
  const u = s.users;
  const r = s.revenue;
  const range = `${s.days} days`;
  const aiToday = s.ai.quizToday + s.ai.chatToday;
  const share = pct(u.activeDay, u.total);
  return h(
    'div',
    { class: 'stat-grid kpi-grid' },
    kpi({
      label: 'Total users',
      iconName: 'users',
      value: fmtNum(u.total),
      sub: `${fmtNum(u.newInRange)} new in ${range} · ${fmtNum(u.newToday)} today`,
      points: s.daily.map((d) => d.users),
      pointsLabel: `Total accounts at the end of each day, last ${range}`,
      color: 'var(--series-brand)',
      href: '#/students',
    }),
    kpi({
      label: 'Active in 24 hours',
      iconName: 'clock',
      value: fmtNum(u.activeDay),
      sub: [`${fmtNum(u.activeWeek)} in the last 7 days`, u.total ? [' · ', h('span', { class: 'kpi-good', title: 'Share of all accounts active in the last 24 hours' }, `${share}%`)] : null],
      points: s.daily.map((d) => d.active),
      pointsLabel: `People who opened the app each day, last ${range}`,
      color: 'var(--series-3)',
      href: '#/usage',
    }),
    kpi({
      label: 'Paid plans',
      iconName: 'dollar',
      value: fmtNum(r.paying + r.granted),
      sub: [`${fmtNum(r.paying)} paying · ${fmtUsd(r.monthlyUsd)}/mo`, r.granted ? ` · ${fmtNum(r.granted)} granted` : null],
      points: s.daily.map((d) => d.paid),
      pointsLabel: `Accounts on a paid plan at the end of each day, last ${range}`,
      color: 'var(--series-4)',
      href: '#/subscriptions',
    }),
    kpi({
      label: 'AI generations today',
      iconName: 'messages',
      value: fmtNum(aiToday),
      sub: [
        `${fmtNum(s.ai.quizToday)} quizzes · ${fmtNum(s.ai.chatToday)} chat · `,
        s.ai.configured ? h('span', { class: 'kpi-good' }, 'Ready') : h('span', { class: 'kpi-warn' }, 'Not set up'),
      ],
      points: s.daily.map((d) => d.quiz + d.chat),
      pointsLabel: `AI quiz generations and chat answers per day, last ${range}`,
      color: 'var(--series-1)',
      href: '#/ai',
    }),
  );
}

// ───────── Charts ─────────

function signupsCard(s) {
  const delta = deltaBadge(s.users.newInRange, s.users.newPrevRange, `Compared with the ${s.days} days before`);
  return card(
    { title: 'New accounts', subtitle: `Per day, last ${s.days} days (UTC)`, actions: delta },
    timeChart({ days: s.daily.map((d) => ({ day: d.day, count: d.signups })), series: [{ key: 'count', label: 'New accounts', color: 'var(--series-brand)' }], ariaLabel: `New accounts per day over the last ${s.days} days` }),
  );
}

function aiCard(s) {
  const series = [
    { key: 'quiz', label: 'Quiz generations', color: 'var(--series-1)' },
    { key: 'chat', label: 'Chat answers', color: 'var(--series-5)' },
  ];
  const actions = h('a', { class: 'link link-arrow', href: '#/ai' }, 'AI controls', icon('arrowRight', 14));
  const total = s.daily.reduce((n, d) => n + d.quiz + d.chat, 0);
  if (total > 0) {
    return card(
      { title: 'AI usage', subtitle: `Per day, last ${s.days} days (UTC)`, actions },
      timeChart({ days: s.daily, series, ariaLabel: `AI quiz generations and chat answers per day over the last ${s.days} days` }),
    );
  }
  const legend = h('ul', { class: 'legend' }, series.map((x) => h('li', null, h('span', { class: 'legend-key', style: { background: x.color } }), h('span', { class: 'legend-label' }, x.label), h('span', { class: 'legend-total' }, '0'))));
  const message = s.ai.configured
    ? [`No AI activity in the last ${s.days} days. `, link('#/settings', 'Run a test call in AI settings')]
    : ['AI isn’t set up yet, so the app can’t generate quizzes or answer chat. ', link('#/settings', 'Add a provider key in AI settings')];
  return card(
    { title: 'AI usage', subtitle: `Per day, last ${s.days} days (UTC)`, actions },
    legend,
    h('div', { class: 'ai-empty' }, h('span', { class: 'ai-empty-icon' }, icon('sparkles', 20)), h('p', null, message)),
  );
}

// ───────── Lists ─────────

function planCard(plans, total) {
  let paidIndex = 0;
  const rows = Object.keys(plans).map((p) => {
    // Free, Trial, then every paid plan in rank order
    const color = p === 'free' || p === 'trial' ? null : PAID_COLORS[paidIndex++ % PAID_COLORS.length];
    const fill = h('span', { class: `bar-fill bar-${p}`, style: { width: `${pct(plans[p], total)}%` } });
    if (color) fill.style.background = color;
    return h(
      'li',
      null,
      h(
        'a',
        { class: 'bar-row', href: `#/students?plan=${p}`, 'aria-label': `${PLAN_LABEL[p] ?? p}: ${plural(plans[p], 'account')}, ${pct(plans[p], total)}%` },
        h('span', { class: 'bar-label' }, PLAN_LABEL[p] ?? p),
        h('span', { class: 'bar-track' }, fill),
        h('span', { class: 'bar-value' }, `${pct(plans[p], total)}%`, h('small', null, ` · ${fmtNum(plans[p])}`)),
      ),
    );
  });
  return card({ title: 'Plans', subtitle: total ? `Where all ${plural(total, 'account')} stand right now` : 'No accounts yet' }, h('ul', { class: 'bars' }, rows));
}

function attentionCard(u) {
  const rows = [
    { label: 'Unverified emails', n: u.unverified, href: '#/students?status=unverified', iconName: 'mail', tone: 'warn' },
    { label: 'Suspended accounts', n: u.suspended, href: '#/students?status=suspended', iconName: 'ban', tone: 'danger' },
    { label: 'AI blocked', n: u.aiBlocked, href: '#/ai?filter=blocked', iconName: 'sparkles', tone: 'warn' },
  ];
  const open = rows.reduce((n, r) => n + r.n, 0);
  return card(
    {
      title: 'Needs a look',
      subtitle: 'Accounts in a special state',
      actions: open ? badge(`${fmtNum(open)} to review`, 'warn', 'alert') : badge('All clear', 'success', 'check'),
    },
    h(
      'ul',
      { class: 'rows' },
      rows.map((r) =>
        h(
          'li',
          null,
          h(
            'a',
            { class: 'row-item', href: r.href },
            h('span', { class: 'row-icon' }, icon(r.iconName, 16)),
            h('span', { class: 'row-text' }, r.label),
            h('span', { class: `count-pill${r.n ? ` count-${r.tone}` : ''}` }, r.n ? fmtNum(r.n) : 'None', icon('right', 14)),
          ),
        ),
      ),
    ),
  );
}

function contentCard(c) {
  const items = [
    ['Library docs', c.docs, 'fileText'],
    ['Saved quizzes', c.quizzes, 'bookmark'],
    ['Quiz attempts', c.attempts, 'target'],
    ['Flashcards', c.flashcards, 'copy'],
    ['Classes', c.classes, 'users'],
  ];
  return card(
    { title: 'Content created', subtitle: 'Across all accounts' },
    h('dl', { class: 'content-list' }, items.map(([k, v, i]) => h('div', { class: 'content-row' }, h('dt', null, icon(i, 16), k), h('dd', { class: 'num' }, fmtNum(v))))),
  );
}

/** Dot and pill colour for an audit entry: what it did (granted, removed, failed), else which area it touched. */
function toneOf(a) {
  if (a.ok === false) return 'danger';
  if (a.ok === true) return 'success';
  const t = actionTone(a.action);
  if (t !== 'neutral') return t;
  if (a.action.startsWith('plan.')) return 'info';
  if (a.action.startsWith('settings.')) return 'warn';
  if (a.action.startsWith('announcement.')) return 'brand';
  return 'neutral';
}

function activityCard(items) {
  const actions = h('a', { class: 'link link-arrow', href: '#/audit' }, 'View all', icon('arrowRight', 14));
  if (items.length === 0) return card({ title: 'Recent admin activity', actions }, h('p', { class: 'muted' }, 'Nothing has been changed from this panel yet.'));
  return card(
    { title: 'Recent admin activity', actions },
    h(
      'ul',
      { class: 'timeline activity' },
      items.map((a) => {
        const tone = toneOf(a);
        const label = a.action === 'settings.ai.test' && a.ok === false ? 'AI connection test failed' : actionLabel(a.action);
        const target = !a.targetLabel
          ? null
          : a.targetType === 'user' && a.targetId
            ? h('a', { class: `badge badge-${tone} badge-link`, href: `#/users/${a.targetId}` }, a.targetLabel)
            : badge(a.targetLabel, tone);
        return h(
          'li',
          null,
          h('span', { class: `timeline-dot dot-${tone}` }),
          h('div', null, h('p', { class: 'timeline-text' }, h('strong', null, label), target), h('p', { class: 'timeline-meta' }, `${a.admin} · ${relTime(a.at)}`)),
        );
      }),
    ),
  );
}

// ───────── Page ─────────

export default function dashboardPage({ query = {} } = {}) {
  const state = { days: RANGES.some((r) => r.value === query.days) ? query.days : '30' };
  const stamp = h('span', { class: 'muted updated' });
  let region;

  const refresh = btn('Refresh', { icon: 'refresh', onclick: () => reload() });
  async function reload() {
    refresh.disabled = true;
    await region.refresh();
    stamp.textContent = `Updated ${clock()}`;
    refresh.disabled = false;
  }

  function quickActions() {
    const action = (label, iconName, onclick) => {
      const b = h('button', { type: 'button', class: 'quick' }, icon(iconName, 18), h('span', null, label));
      b.addEventListener('click', async () => {
        b.disabled = true;
        try {
          await onclick(b);
        } finally {
          b.disabled = false;
        }
      });
      return b;
    };
    return card(
      { title: 'Quick actions', subtitle: 'Common admin tasks, one click away' },
      h(
        'div',
        { class: 'quick-grid' },
        action('Grant plan', 'plus', async () => {
          if (await grantPlanDialog()) reload();
        }),
        action('Send announcement', 'megaphone', () => {
          location.hash = '#/announcements?compose=1';
        }),
        action('Test AI provider', 'settings', async (b) => {
          b.querySelector('span').textContent = 'Testing…';
          const r = await attempt(() => post('/settings/ai/test', {}));
          b.querySelector('span').textContent = 'Test AI provider';
          if (!r) return;
          toast(r.ok ? `AI provider answered · ${r.model} · ${fmtMs(r.latencyMs)}` : r.message || 'The test failed.', r.ok ? 'success' : 'error');
          reload(); // the test is now the newest audit entry
        }),
        action('Export audit log', 'download', async () => {
          const file = await attempt(() => download('/audit/export'));
          if (file && file !== true) {
            saveFile(file.blob, file.name);
            toast('Audit log downloaded');
            reload();
          }
        }),
      ),
    );
  }

  function view(s) {
    return h(
      'div',
      { class: 'stack-lg' },
      headline(s),
      !s.ai.configured
        ? h('div', { class: 'callout callout-warn', role: 'status' }, icon('alert', 18), h('p', null, h('strong', null, 'AI is not configured. '), 'Add a provider key in ', link('#/settings', 'AI settings'), ' so quiz generation and chat work for users.'))
        : null,
      h('div', { class: 'grid-2' }, signupsCard(s), aiCard(s)),
      h('div', { class: 'grid-3' }, planCard(s.plans, s.users.total), attentionCard(s.users), contentCard(s.content)),
      h('div', { class: 'grid-dash' }, activityCard(s.recentAudit), quickActions()),
    );
  }

  region = asyncRegion({
    skeleton: 'stats',
    view,
    load: async () => {
      const [s] = await Promise.all([get('/stats', { days: state.days }), ensurePlans()]); // plan names come from the live catalogue
      return s;
    },
  });

  const range = segmented({
    label: 'Time range',
    value: state.days,
    options: RANGES,
    onChange: (days) => {
      state.days = days;
      replaceQuery('/dashboard', { days: days === '30' ? '' : days });
      reload();
    },
  });

  reload();
  // Keep the numbers current while the page is on screen; a hidden tab waits until it is visible again.
  const timer = setInterval(() => {
    if (document.visibilityState === 'visible') reload();
  }, AUTO_REFRESH_MS);
  const onVisible = () => {
    if (document.visibilityState === 'visible') reload();
  };
  document.addEventListener('visibilitychange', onVisible);

  const el = h('div', null, pageHeader({ title: 'Overview', subtitle: 'How StudyBuddy is doing right now', actions: [range, stamp, refresh] }), region);
  el.destroy = () => {
    clearInterval(timer);
    document.removeEventListener('visibilitychange', onVisible);
    region.dispose();
  };
  return el;
}
