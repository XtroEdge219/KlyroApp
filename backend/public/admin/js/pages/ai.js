import { get, post } from '../api.js';
import { timeChart } from '../charts.js';
import { asyncRegion, attempt, avatar, badge, btn, card, confirmDialog, dataTable, emptyState, formDialog, meter, pageHeader, pager, searchBox, segmented, statCard, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtMs, fmtNum, fmtTokens, relTime } from '../format.js';
import { actionMenu } from '../menu.js';
import { replaceQuery } from '../router.js';

const FILTERS = [{ value: 'used', label: 'Used this month' }, { value: 'blocked', label: 'Blocked' }, { value: 'all', label: 'Everyone' }];
const CALL_FILTERS = [{ value: 'all', label: 'All' }, { value: 'errors', label: 'Failed only' }];

const person = (r) =>
  h('a', { class: 'user-cell', href: `#/users/${r.id}` }, avatar(r.name, r.email, 32), h('span', { class: 'user-cell-text' }, h('strong', null, r.name || r.email.split('@')[0]), h('span', null, r.email)));

const usage = (r) =>
  h(
    'div',
    { class: 'usage-cell' },
    h('span', null, `${fmtNum(r.quiz)} / ${fmtNum(r.quizLimit)} quizzes & sets`),
    meter(r.quiz, r.quizLimit, { label: `${r.email} quiz and question set generations` }),
    h('small', { class: 'cell-sub' }, `${fmtNum(r.chat)} chat · ${fmtTokens(r.tokens)} tokens`),
  );

export default function aiPage({ query }) {
  const state = { filter: FILTERS.some((f) => f.value === query.filter) ? query.filter : 'used', q: query.q ?? '', page: Number(query.page) || 1 };
  const callState = { filter: 'all', page: 1 };

  const overview = asyncRegion({ load: () => get('/ai/overview'), skeleton: 'stats', view: overviewView });

  const reloadAll = () => {
    overview.refresh();
    users.refresh();
    calls.refresh();
  };
  const block = (r) =>
    formDialog({
      title: 'Block AI for this user?',
      description: `${r.email} keeps their account, but quiz generation and AI chat stop working.`,
      fields: [{ name: 'reason', label: 'Reason', type: 'textarea', maxlength: 300 }],
      submitLabel: 'Block AI',
      danger: true,
      onSubmit: (v) => post(`/users/${r.id}/ai/block`, { blocked: true, reason: v.reason }),
    }).then((ok) => {
      if (ok) {
        toast('AI blocked');
        reloadAll();
      }
    });
  const allow = async (r) => {
    if (await attempt(() => post(`/users/${r.id}/ai/block`, { blocked: false }), 'AI allowed again')) reloadAll();
  };
  const reset = (r) =>
    confirmDialog({ title: 'Reset this month’s quota?', message: `Gives ${r.email} back the ${fmtNum(r.quiz)} quiz and question set generation${r.quiz === 1 ? '' : 's'} used so far.`, confirmLabel: 'Reset quota', onConfirm: () => post(`/users/${r.id}/ai/reset-quota`) }).then((ok) => {
      if (ok) {
        toast('Quota reset');
        reloadAll();
      }
    });

  const rowMenu = (r) =>
    actionMenu({
      label: `Actions for ${r.email}`,
      items: [
        { label: 'View user', icon: 'users', onSelect: () => (location.hash = `#/users/${r.id}`) },
        { label: 'Reset quota', icon: 'refresh', onSelect: () => reset(r), disabled: r.quiz === 0 },
        'separator',
        r.aiBlocked ? { label: 'Allow AI', icon: 'circleCheck', onSelect: () => allow(r) } : { label: 'Block AI', icon: 'ban', danger: true, onSelect: () => block(r) },
      ],
    });

  const users = asyncRegion({
    label: 'Loading AI usage…',
    load: () => get('/ai/users', { ...state }),
    emptyWhen: (d) => d.total === 0,
    empty: () => {
      const searching = state.q.trim() !== '';
      return emptyState({
        iconName: 'sparkles',
        title: searching ? 'No one matches that search' : state.filter === 'blocked' ? 'No one is blocked' : 'No AI activity yet',
        text: searching ? 'Try a different name or email, or switch the filter.' : state.filter === 'blocked' ? 'People you block from AI show up here.' : 'Switch to “Everyone” to manage anyone, or wait for usage this month.',
      });
    },
    view: (d) =>
      h(
        'div',
        null,
        dataTable({
          caption: 'AI usage by user',
          rows: d.items,
          columns: [
            { label: 'User', render: person },
            { label: 'Usage this month', render: usage },
            { label: 'AI access', render: (r) => (r.aiBlocked ? badge('Blocked', 'warn', 'ban') : badge('Allowed', 'success')) },
            { label: 'Actions', className: 'actions', render: rowMenu },
          ],
        }),
        pager(d, (page) => change({ page }), 'people'),
      ),
  });

  const calls = asyncRegion({
    label: 'Loading AI calls…',
    load: () => get('/ai/calls', { ...callState }),
    emptyWhen: (d) => d.total === 0,
    empty: () =>
      emptyState({
        iconName: 'sparkles',
        title: callState.filter === 'errors' ? 'No failed requests' : 'No AI requests recorded yet',
        text: 'Every answer the app asks the AI for shows up here, with the model that gave it.',
      }),
    view: (d) =>
      h(
        'div',
        null,
        dataTable({
          caption: 'Recent AI requests',
          rows: d.items,
          columns: [
            { label: 'When', render: (c) => h('span', { title: c.at }, relTime(c.at)) },
            { label: 'User', render: (c) => (c.user ? person(c.user) : '—') },
            { label: 'Model', render: (c) => h('span', { class: 'cell-wrap' }, c.model || '—', c.provider ? h('small', { class: 'cell-sub' }, c.provider) : null) },
            {
              label: 'Result',
              render: (c) =>
                h(
                  'span',
                  { class: 'cell-wrap' },
                  c.ok ? badge('Answered', 'success') : badge(c.errorCode || 'Failed', 'danger', 'alert'),
                  h('small', { class: 'cell-sub' }, c.ok ? `${fmtTokens((c.promptTokens ?? 0) + (c.completionTokens ?? 0))} tokens · ${fmtMs(c.latencyMs)}` : fmtMs(c.latencyMs)),
                ),
            },
          ],
        }),
        pager(d, (page) => {
          callState.page = page;
          calls.refresh();
        }, 'requests'),
      ),
  });

  function change(patch) {
    Object.assign(state, patch);
    if (!('page' in patch)) state.page = 1;
    replaceQuery('/ai', { ...state, filter: state.filter === 'used' ? '' : state.filter });
    users.refresh();
  }

  const callFilter = segmented({
    label: 'Requests',
    options: CALL_FILTERS,
    value: callState.filter,
    onChange: (filter) => {
      Object.assign(callState, { filter, page: 1 });
      calls.refresh();
    },
  });
  const peopleFilter = segmented({ label: 'Show', options: FILTERS, value: state.filter, onChange: (v) => change({ filter: v }) });
  const search = searchBox({ placeholder: 'Search name or email', value: state.q, onInput: (q) => change({ q }) });

  reloadAll();
  const el = h(
    'div',
    { class: 'stack-lg ai-page' },
    pageHeader({ title: 'AI usage', subtitle: 'Quiz and question set generation, and chat. Plan limits apply to quizzes and sets together; block or reset individual users below.', actions: btn('AI settings', { icon: 'settings', href: '#/settings' }) }),
    overview,
    card({ title: 'Recent requests', collapsible: 'ai-recent', subtitle: 'Newest first', actions: callFilter, className: 'card-flush ai-card' }, calls),
    card({ title: 'People & Quotas', collapsible: 'ai-people', subtitle: 'Block AI or give a month’s quizzes back', actions: h('div', { class: 'ai-head-actions' }, search, peopleFilter), className: 'card-flush ai-card' }, users),
  );
  el.destroy = () => {
    overview.dispose();
    users.dispose();
    calls.dispose();
  };
  return el;
}

function overviewView(o) {
  const empty = o.byDay.every((d) => !d.quiz && !d.chat);
  const chart = timeChart({
    days: o.byDay,
    series: [{ key: 'quiz', label: 'Quizzes & sets', color: 'var(--series-1)' }, { key: 'chat', label: 'Chat answers', color: 'var(--series-2)' }],
    ariaLabel: 'AI quiz and question set generations and chat answers per day over the last 30 days',
  });
  if (empty) {
    chart.querySelector('.chart-plot')?.append(
      h('div', { class: 'chart-empty' }, h('strong', null, 'No AI usage data yet'), h('span', null, o.configured && o.enabled ? 'Daily metrics appear here as soon as someone uses AI' : 'Connect a provider in AI settings to populate daily metrics')),
    );
  }
  const tokensIn = o.health.promptTokens;
  const tokensOut = o.health.completionTokens;
  return h(
    'div',
    { class: 'stack-lg' },
    providerCallout(o),
    h(
      'div',
      { class: 'stat-grid' },
      statCard({ label: 'Quizzes & sets this month', value: fmtNum(o.month.quiz), sub: `(${fmtNum(o.month.sets ?? 0)} question sets · ${fmtNum(o.today.quiz)} today)` }),
      statCard({ label: 'Chat answers', value: fmtNum(o.month.chat), sub: `(${fmtNum(o.today.chat)} today)` }),
      statCard({ label: 'Tokens', value: fmtTokens(tokensIn + tokensOut), sub: `(${fmtTokens(tokensIn)} in · ${fmtTokens(tokensOut)} out)` }),
      statCard({
        label: 'Avg latency & errors',
        value: o.health.lastOkAt ? fmtMs(o.health.avgLatencyMs) : '—',
        sub: `(${fmtNum(o.health.errorsMonth)} failed · ${fmtNum(o.month.users)} active ${o.month.users === 1 ? 'user' : 'users'})`,
      }),
    ),
    h(
      'div',
      { class: o.byModel.length ? 'ai-split ai-split-chart' : 'stack-lg' },
      card({ title: 'Daily usage', collapsible: 'ai-daily', subtitle: 'Last 30 days (UTC)' }, chart),
      o.byModel.length
        ? card(
            { title: 'By model', collapsible: 'ai-models', subtitle: 'This month' },
            dataTable({
              caption: 'AI usage by model',
              rows: o.byModel,
              columns: [
                { label: 'Model', render: (m) => h('strong', null, m.model || 'Unknown') },
                { label: 'Provider', render: (m) => m.provider || '—' },
                { label: 'Requests', render: (m) => fmtNum(m.calls), align: 'right' },
                { label: 'Failed', render: (m) => fmtNum(m.errors), align: 'right' },
                { label: 'Tokens', render: (m) => fmtTokens(m.tokens), align: 'right' },
              ],
            }),
          )
        : null,
    ),
  );
}

function providerCallout(o) {
  const configure = btn('Configure AI', { variant: 'primary', size: 'sm', href: '#/settings' });
  configure.classList.add('callout-action');
  configure.append(icon('arrowRight', 16));
  if (!o.enabled) {
    return h('div', { class: 'callout callout-warn', role: 'status' }, icon('ban', 18), h('p', null, h('strong', null, 'AI is switched off. '), 'Nothing can be generated until it is turned back on.'), configure);
  }
  if (!o.configured) {
    return h('div', { class: 'callout callout-warn', role: 'status' }, icon('alert', 18), h('p', null, h('strong', null, 'AI is not set up. '), 'Add a provider, model and API key to start tracking usage.'), configure);
  }
  const change = h('a', { class: 'btn btn-secondary btn-sm callout-action', href: '#/settings' }, h('span', null, 'AI settings'));
  return h('div', { class: 'callout callout-ok', role: 'status' }, icon('circleCheck', 18), h('p', null, h('strong', null, 'AI is on. '), `${o.provider}, model ${o.model}, up to ${fmtNum(o.perMinute)} requests per minute per user.`), change);
}
