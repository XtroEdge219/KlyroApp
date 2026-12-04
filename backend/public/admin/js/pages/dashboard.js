import { get } from '../api.js';
import { timeChart } from '../charts.js';
import { asyncRegion, badge, btn, card, link, pageHeader, statCard } from '../components.js';
import { h, icon } from '../dom.js';
import { actionLabel, fmtNum, fmtUsd, pct, PLAN_LABEL, relTime } from '../format.js';

function planCard(plans, total) {
  return card(
    { title: 'Plans', subtitle: 'Where every account stands right now' },
    h(
      'ul',
      { class: 'bars' },
      Object.keys(plans).map((p) => // Free, Trial, then every paid plan in rank order
        h(
          'li',
          null,
          h('a', { class: 'bar-row', href: `#/students?plan=${p}` }, h('span', { class: 'bar-label' }, PLAN_LABEL[p] ?? p), h('span', { class: 'bar-track' }, h('span', { class: `bar-fill bar-${p}`, style: { width: `${pct(plans[p], total)}%` } })), h('span', { class: 'bar-value' }, fmtNum(plans[p]), h('small', null, ` ${pct(plans[p], total)}%`))),
        ),
      ),
    ),
  );
}

function attentionCard(u) {
  const rows = [
    { label: 'Unverified emails', n: u.unverified, href: '#/students?status=unverified', iconName: 'mail' },
    { label: 'Suspended accounts', n: u.suspended, href: '#/students?status=suspended', iconName: 'ban' },
    { label: 'AI blocked', n: u.aiBlocked, href: '#/ai?filter=blocked', iconName: 'sparkles' },
  ];
  return card(
    { title: 'Needs a look', subtitle: 'Accounts in a special state' },
    h(
      'ul',
      { class: 'rows' },
      rows.map((r) =>
        h('li', null, h('a', { class: 'row-item', href: r.href }, h('span', { class: 'row-icon' }, icon(r.iconName, 16)), h('span', { class: 'row-text' }, r.label), r.n > 0 ? badge(fmtNum(r.n), r.iconName === 'ban' ? 'danger' : 'warn') : h('span', { class: 'row-zero' }, 'None'), icon('right', 16))),
      ),
    ),
  );
}

function contentCard(c) {
  const items = [
    ['Library docs', c.docs],
    ['Saved quizzes', c.quizzes],
    ['Quiz attempts', c.attempts],
    ['Flashcards', c.flashcards],
    ['Classes', c.classes],
  ];
  return card({ title: 'Content created', subtitle: 'Across all accounts' }, h('dl', { class: 'kv kv-tight' }, items.map(([k, v]) => h('div', { class: 'kv-row' }, h('dt', null, k), h('dd', { class: 'num' }, fmtNum(v))))));
}

function activityCard(items) {
  return card(
    { title: 'Recent admin activity', actions: link('#/audit', 'View all') },
    items.length === 0
      ? h('p', { class: 'muted' }, 'Nothing has been changed from this panel yet.')
      : h(
          'ul',
          { class: 'timeline' },
          items.map((a) =>
            h(
              'li',
              null,
              h('span', { class: 'timeline-dot' }),
              h('div', null, h('p', { class: 'timeline-text' }, h('strong', null, actionLabel(a.action)), a.targetLabel ? [' · ', a.targetType === 'user' && a.targetId ? link(`#/users/${a.targetId}`, a.targetLabel) : a.targetLabel] : null), h('p', { class: 'timeline-meta' }, `${a.admin} · ${relTime(a.at)}`)),
            ),
          ),
        ),
  );
}

function view(s) {
  const u = s.users;
  const paid = Object.entries(s.plans).reduce((n, [id, c]) => (id === 'free' || id === 'trial' ? n : n + c), 0);
  return h(
    'div',
    { class: 'stack-lg' },
    h(
      'div',
      { class: 'stat-grid' },
      statCard({ label: 'Total users', value: fmtNum(u.total), sub: `${fmtNum(u.newWeek)} new this week · ${fmtNum(u.newToday)} today`, href: '#/students' }),
      statCard({ label: 'Active in 24 hours', value: fmtNum(u.activeDay), sub: `${fmtNum(u.activeWeek)} in the last 7 days`, href: '#/usage' }),
      statCard({ label: 'Paid plans', value: fmtNum(paid), sub: `${fmtUsd(s.revenue.monthlyUsd)}/month billed through the App Store`, href: '#/subscriptions' }),
      statCard({ label: 'AI generations today', value: fmtNum(s.ai.quizToday + s.ai.chatToday), sub: `${fmtNum(s.ai.quizToday)} quizzes · ${fmtNum(s.ai.chatToday)} chat`, href: '#/ai' }),
    ),
    !s.ai.configured
      ? h('div', { class: 'callout callout-warn', role: 'status' }, icon('alert', 18), h('p', null, h('strong', null, 'AI is not configured. '), 'Set ', h('code', { class: 'mono' }, 'AI_API_KEY'), ' in the backend environment so quiz generation and chat work for users.'))
      : null,
    h(
      'div',
      { class: 'grid-2' },
      card({ title: 'New accounts', subtitle: 'Per day, last 30 days (UTC)' }, timeChart({ days: s.signupsByDay, series: [{ key: 'count', label: 'New accounts', color: 'var(--series-brand)' }], ariaLabel: 'New accounts per day over the last 30 days' })),
      card(
        { title: 'AI usage', subtitle: 'Per day, last 30 days (UTC)', actions: link('#/ai', 'AI controls') },
        timeChart({ days: s.aiByDay, series: [{ key: 'quiz', label: 'Quiz generations', color: 'var(--series-1)' }, { key: 'chat', label: 'Chat answers', color: 'var(--series-2)' }], ariaLabel: 'AI quiz generations and chat answers per day over the last 30 days' }),
      ),
    ),
    h('div', { class: 'grid-3' }, planCard(s.plans, u.total), attentionCard(u), contentCard(s.content)),
    activityCard(s.recentAudit),
  );
}

export default function dashboardPage() {
  const region = asyncRegion({ load: () => get('/stats'), skeleton: 'stats', view });
  const stamp = h('span', { class: 'muted' });
  const refresh = btn('Refresh', {
    icon: 'refresh',
    onclick: async () => {
      refresh.disabled = true;
      await region.refresh();
      stamp.textContent = `Updated ${new Date().toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })}`;
      refresh.disabled = false;
    },
  });
  region.refresh().then(() => {
    stamp.textContent = `Updated ${new Date().toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })}`;
  });
  const el = h('div', null, pageHeader({ title: 'Overview', subtitle: 'How StudyBuddy is doing right now.', actions: [stamp, refresh] }), region);
  el.destroy = () => region.dispose();
  return el;
}
