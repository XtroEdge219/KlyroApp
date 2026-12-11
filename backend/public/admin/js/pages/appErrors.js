import { del, get, patch } from '../api.js';
import { asyncRegion, avatar, badge, btn, card, confirmDialog, copyButton, dataTable, emptyState, kv, pageHeader, pager, searchBox, segmented, statCard, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { dropdown } from '../dropdown.js';
import { fmtDateTime, fmtNum, plural, relTime } from '../format.js';
import { metricCard } from '../metrics.js';
import { replaceQuery } from '../router.js';
import { openSheet } from '../sheet.js';

// App errors: crash reports the app sends (kept 30 days), grouped by message. Resolving a group marks every report
// in it; a new report of the same error reopens it by itself.

const STATUS_TABS = [
  { value: 'open', label: 'Open' },
  { value: 'resolved', label: 'Resolved' },
  { value: 'all', label: 'All' },
];
const PLATFORM = { ios: 'iPhone', android: 'Android', web: 'Web', macos: 'Mac', windows: 'Windows', linux: 'Linux' };
const platformLabel = (p) => PLATFORM[p?.toLowerCase()] ?? p ?? '';

const statusBadge = (e) => (e.open ? badge('Open', 'danger', 'alert') : badge('Resolved', 'success', 'check'));

function messageCell(e) {
  const where = [e.platforms.map(platformLabel).join(', '), e.versions.length ? `app ${e.versions.slice(0, 3).join(', ')}` : ''].filter(Boolean).join(' · ');
  return h('span', { class: 'cell-2 err-cell' }, h('span', { class: `err-message${e.open ? ' is-open' : ''}` }, e.message), where ? h('small', null, where) : null);
}

function reporter(u) {
  if (!u) return h('span', { class: 'muted' }, 'Signed out');
  return h('a', { class: 'user-cell', href: `#/users/${u.id}` }, avatar(u.name, u.email, 24), h('span', { class: 'user-cell-text' }, h('strong', null, u.name || u.email.split('@')[0]), h('span', null, u.email)));
}

export default function appErrorsPage({ query }) {
  const state = {
    status: STATUS_TABS.some((t) => t.value === query.status) ? query.status : 'open',
    platform: query.platform ?? '',
    q: query.q ?? '',
    page: Number(query.page) || 1,
  };
  let platforms = [];

  const stats = asyncRegion({
    skeleton: 'stats',
    load: () => get('/errors/summary'),
    view: (s) =>
      h(
        'div',
        { class: 'stat-grid' },
        statCard({ label: 'Open errors', value: fmtNum(s.openGroups), sub: s.openGroups ? 'Different problems still unresolved' : 'Nothing waiting', href: '#/errors' }),
        statCard({ label: 'Last 24 hours', value: fmtNum(s.day), sub: s.lastAt ? `Latest ${relTime(s.lastAt)}` : 'No reports yet' }),
        metricCard({
          label: 'Last 7 days',
          value: fmtNum(s.week),
          subs: [`${fmtNum(s.total)} reports kept (30 days)`],
          points: s.daily.map((d) => d.count),
          pointsLabel: 'Reports per day over the last 14 days',
          color: 'var(--danger)',
        }),
        statCard({ label: 'People affected', value: fmtNum(s.usersWeek), sub: 'Signed-in accounts, last 7 days' }),
      ),
  });

  const region = asyncRegion({
    label: 'Loading app errors…',
    load: async () => {
      const d = await get('/errors', { status: state.status, platform: state.platform, q: state.q, page: state.page });
      if (d.platforms.join() !== platforms.join()) {
        platforms = d.platforms;
        paintPlatforms();
      }
      return d;
    },
    emptyWhen: (d) => d.total === 0,
    empty: () =>
      state.q || state.platform
        ? emptyState({ iconName: 'search', title: 'Nothing matches', text: 'Try another search or platform.' })
        : state.status === 'open'
          ? emptyState({ iconName: 'circleCheck', title: 'No open errors', text: 'When the app reports a crash or a failed screen, it shows up here.' })
          : emptyState({ iconName: 'bug', title: 'No errors here', text: 'Reports are kept for 30 days.' }),
    view: (d) =>
      h(
        'div',
        null,
        dataTable({
          caption: 'App errors',
          rows: d.items,
          onRowClick: (e) => openError(e),
          columns: [
            { label: 'Error', render: messageCell },
            { label: 'Reports', align: 'right', render: (e) => h('span', { class: 'cell-2' }, h('strong', null, fmtNum(e.reports)), e.open && e.openReports !== e.reports ? h('small', null, `${fmtNum(e.openReports)} new`) : null) },
            { label: 'People', align: 'right', render: (e) => fmtNum(e.users) },
            { label: 'Status', render: statusBadge },
            { label: 'Last seen', render: (e) => h('span', { class: 'cell-2', title: fmtDateTime(e.lastSeen) }, h('span', null, relTime(e.lastSeen)), h('small', null, `First ${relTime(e.firstSeen)}`)) },
          ],
        }),
        pager(d, (page) => change({ page }), 'errors'),
      ),
  });

  const refreshAll = () => {
    stats.refresh();
    region.refresh();
  };

  function openError(row) {
    let changed = false;
    const sheet = openSheet({ label: 'App error', wide: true });
    sheet.render({ body: h('p', { class: 'sheet-loading' }, h('span', { class: 'spinner spinner-sm' }), 'Loading reports…') });

    async function load() {
      try {
        paint((await get(`/errors/${row.key}`)).item);
      } catch (e) {
        sheet.render({ body: h('p', { class: 'callout callout-danger' }, icon('alert', 18), h('span', null, e.message)) });
      }
    }

    async function setStatus(e, status) {
      sheet.busy = true;
      try {
        await patch(`/errors/${e.key}`, { status });
        changed = true;
        toast(status === 'resolved' ? 'Marked resolved' : 'Reopened');
        sheet.busy = false;
        await load();
      } catch (err) {
        toast(err.message, 'error');
      } finally {
        sheet.busy = false;
      }
    }

    function remove(e) {
      confirmDialog({
        title: 'Delete this error?',
        message: `All ${plural(e.reports, 'report')} of it are deleted for good. If it happens again it comes back as a new error.`,
        confirmLabel: 'Delete error',
        danger: true,
        onConfirm: () => del(`/errors/${e.key}`),
      }).then((ok) => {
        if (!ok) return;
        toast('Error deleted');
        sheet.close(true);
      });
    }

    function paint(e) {
      sheet.render({
        head: h(
          'div',
          { class: 'fb-head' },
          h('p', { class: 'err-title' }, e.message),
          h('div', { class: 'badge-row' }, statusBadge(e), ...e.platforms.map((p) => badge(platformLabel(p), 'neutral'))),
        ),
        body: h(
          'div',
          { class: 'stack' },
          kv([
            ['Reports', `${fmtNum(e.reports)}${e.open && e.openReports !== e.reports ? ` (${fmtNum(e.openReports)} since it was resolved)` : ''}`],
            ['People', fmtNum(e.users)],
            ['First seen', fmtDateTime(e.firstSeen)],
            ['Last seen', `${fmtDateTime(e.lastSeen)} (${relTime(e.lastSeen)})`],
            ['App versions', e.versions.length ? e.versions.join(', ') : '—'],
            e.resolvedAt ? ['Resolved', `${fmtDateTime(e.resolvedAt)}${e.resolvedBy ? ` by ${e.resolvedBy}` : ''}`] : null,
          ]),
          h('h3', { class: 'sheet-label' }, `Latest ${plural(e.latest.length, 'report')}`),
          h(
            'ol',
            { class: 'err-reports' },
            e.latest.map((r) =>
              h(
                'li',
                { class: 'err-report' },
                h(
                  'div',
                  { class: 'err-report-top' },
                  reporter(r.user),
                  h('span', { class: 'err-report-meta', title: fmtDateTime(r.at) }, [platformLabel(r.platform), r.appVersion ? `app ${r.appVersion}` : '', relTime(r.at)].filter(Boolean).join(' · ')),
                ),
                r.context ? h('p', { class: 'err-context' }, h('span', { class: 'muted' }, 'Where: '), r.context) : null,
                r.stack
                  ? h('details', { class: 'err-stack' }, h('summary', null, 'Stack trace'), h('pre', { class: 'mono' }, r.stack), h('div', { class: 'err-copy' }, copyButton(r.stack, 'Copy stack trace')))
                  : h('p', { class: 'muted err-context' }, 'No stack trace was sent.'),
              ),
            ),
          ),
        ),
        foot: [
          btn('Delete', { variant: 'ghost', icon: 'trash', onclick: () => remove(e) }),
          h('span', { class: 'sheet-foot-spacer' }),
          btn('Close', { onclick: () => sheet.close(changed) }),
          e.open
            ? btn('Mark resolved', { variant: 'primary', icon: 'check', onclick: () => setStatus(e, 'resolved') })
            : btn('Reopen', { icon: 'undo', onclick: () => setStatus(e, 'open') }),
        ],
      });
    }

    load();
    sheet.closed.then((r) => (r || changed) && refreshAll());
  }

  function change(p) {
    Object.assign(state, p);
    if (!('page' in p)) state.page = 1;
    replaceQuery('/errors', { ...state, status: state.status === 'open' ? '' : state.status, page: state.page > 1 ? state.page : '' });
    region.refresh();
  }

  const tabs = segmented({ label: 'Show', options: STATUS_TABS, value: state.status, onChange: (v) => change({ status: v }) });
  const search = searchBox({ placeholder: 'Search messages, screens or versions', value: state.q, onInput: (q) => change({ q }) });
  const platformSlot = h('span', { class: 'page-filter-slot' });
  function paintPlatforms() {
    const options = [{ value: '', label: 'Any platform' }, ...platforms.map((p) => ({ value: p, label: platformLabel(p) }))];
    if (state.platform && !platforms.includes(state.platform)) options.push({ value: state.platform, label: platformLabel(state.platform) });
    platformSlot.replaceChildren(dropdown({ options, value: state.platform, ariaLabel: 'Platform', onChange: (v) => change({ platform: v }) }));
  }
  paintPlatforms();
  const filters = h('div', { class: 'page-filters' }, search, platformSlot);

  stats.refresh();
  region.refresh();
  const head = pageHeader({ title: 'App errors', subtitle: 'Crashes and failed screens reported by the app, grouped by message. Kept for 30 days.', actions: filters });
  head.append(h('div', { class: 'page-tabs' }, tabs));
  const el = h('div', null, head, h('div', { class: 'stack-lg' }, stats, card({ className: 'card-flush' }, region)));
  el.destroy = () => {
    stats.dispose();
    region.dispose();
  };
  return el;
}
