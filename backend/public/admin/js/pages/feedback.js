import { get, patch, post } from '../api.js';
import { asyncRegion, avatar, badge, btn, card, dataTable, emptyState, pageHeader, pager, searchBox, segmented, statCard, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { dropdown } from '../dropdown.js';
import { fmtDateTime, fmtNum, relTime } from '../format.js';
import { replaceQuery } from '../router.js';
import { openSheet } from '../sheet.js';

// Feedback inbox: what people sent from the app (Profile › Send feedback). Opening a message marks it read;
// a reply goes to their in-app notifications and marks it resolved.

const STATUS_TABS = [
  { value: 'new', label: 'New' },
  { value: 'read', label: 'Read' },
  { value: 'resolved', label: 'Resolved' },
  { value: 'all', label: 'All' },
];
const CATEGORIES = [
  { value: '', label: 'Any topic' },
  { value: 'bug', label: 'Problems' },
  { value: 'idea', label: 'Ideas' },
  { value: 'question', label: 'Questions' },
  { value: 'other', label: 'Other' },
];
const CATEGORY = {
  bug: ['Problem', 'danger', 'alert'],
  idea: ['Idea', 'brand', 'sparkles'],
  question: ['Question', 'info', 'info'],
  other: ['Other', 'neutral', 'messages'],
};
const STATUS = { new: ['New', 'warn'], read: ['Read', 'neutral'], resolved: ['Resolved', 'success'] };
const PLATFORM = { ios: 'iPhone', android: 'Android', web: 'Web', macos: 'Mac', windows: 'Windows', linux: 'Linux' };

const categoryBadge = (c) => badge(...(CATEGORY[c] ?? [c, 'neutral']));
const statusBadge = (s) => badge(...(STATUS[s] ?? [s, 'neutral']));
const deviceText = (f) => [PLATFORM[f.platform?.toLowerCase()] ?? f.platform, f.appVersion ? `app ${f.appVersion}` : ''].filter(Boolean).join(' · ');

function sender(f) {
  const name = f.name || f.email?.split('@')[0] || 'Deleted account';
  const text = h('span', { class: 'user-cell-text' }, h('strong', null, name), h('span', null, f.accountDeleted ? 'Account deleted' : f.email));
  if (f.accountDeleted || !f.userId) return h('span', { class: 'user-cell' }, avatar(name, f.email, 32), text);
  return h('a', { class: 'user-cell', href: `#/users/${f.userId}`, onclick: (e) => e.stopPropagation() }, avatar(f.name, f.email, 32), text);
}

export default function feedbackPage({ query }) {
  const state = {
    status: STATUS_TABS.some((t) => t.value === query.status) ? query.status : 'new',
    category: CATEGORIES.some((c) => c.value === query.category) ? query.category : '',
    q: query.q ?? '',
    page: Number(query.page) || 1,
  };

  const stats = asyncRegion({
    skeleton: 'stats',
    load: () => get('/feedback', { status: 'new', pageSize: 1 }),
    view: ({ summary: s }) =>
      h(
        'div',
        { class: 'stat-grid' },
        statCard({ label: 'New', value: fmtNum(s.new), sub: s.new ? 'Not opened yet' : 'All caught up', href: '#/feedback' }),
        statCard({ label: 'Open problems', value: fmtNum(s.openBugs), sub: 'Bug reports not resolved', href: '#/feedback?status=all&category=bug' }),
        statCard({ label: 'Read', value: fmtNum(s.read), sub: 'Opened, no reply yet', href: '#/feedback?status=read' }),
        statCard({ label: 'Resolved', value: fmtNum(s.resolved), sub: `${fmtNum(s.total)} messages in total`, href: '#/feedback?status=resolved' }),
      ),
  });

  const region = asyncRegion({
    label: 'Loading feedback…',
    load: () => get('/feedback', { status: state.status === 'all' ? '' : state.status, category: state.category, q: state.q, page: state.page }),
    emptyWhen: (d) => d.total === 0,
    empty: () =>
      state.q || state.category
        ? emptyState({ iconName: 'search', title: 'Nothing matches', text: 'Try another search or topic.' })
        : state.status === 'new'
          ? emptyState({ iconName: 'inbox', title: 'No new feedback', text: 'Messages people send from Profile › Send feedback land here.' })
          : emptyState({ iconName: 'inbox', title: 'Nothing here yet', text: 'Messages people send from the app show up here.' }),
    view: (d) =>
      h(
        'div',
        null,
        dataTable({
          caption: 'Feedback',
          rows: d.items,
          onRowClick: (f) => openMessage(f),
          columns: [
            { label: 'From', render: sender },
            { label: 'Topic', render: (f) => categoryBadge(f.category) },
            { label: 'Message', render: (f) => h('span', { class: `fb-snippet${f.status === 'new' ? ' is-new' : ''}` }, f.message) },
            { label: 'Status', render: (f) => statusBadge(f.status) },
            { label: 'Received', render: (f) => h('span', { class: 'cell-2', title: fmtDateTime(f.at) }, h('span', null, relTime(f.at)), deviceText(f) ? h('small', null, deviceText(f)) : null) },
          ],
        }),
        pager(d, (page) => change({ page }), 'messages'),
      ),
  });

  const refreshAll = () => {
    stats.refresh();
    region.refresh();
  };

  // One message in a side sheet: read it, change its status, reply.
  function openMessage(item) {
    let f = item;
    let changed = false;
    const sheet = openSheet({ label: 'Feedback' });
    const reply = h('textarea', { id: 'fb-reply', class: 'input', rows: 5, maxlength: 1000, placeholder: 'Thanks for telling us…' });
    const count = h('span', { class: 'counter' });
    const replyError = h('p', { class: 'form-error', role: 'alert', hidden: true });
    const sendBtn = btn('Send reply', { variant: 'primary', icon: 'send', onclick: () => send() });
    const paintCount = () => {
      count.textContent = `${reply.value.length} / 1000`;
      sendBtn.disabled = !reply.value.trim() || f.accountDeleted;
    };
    reply.addEventListener('input', paintCount);
    const statusSeg = segmented({
      label: 'Status',
      value: f.status,
      options: [{ value: 'new', label: 'New' }, { value: 'read', label: 'Read' }, { value: 'resolved', label: 'Resolved' }],
      onChange: async (s) => {
        try {
          f = (await patch(`/feedback/${f.id}`, { status: s })).item;
          changed = true;
          toast(`Marked ${STATUS[s][0].toLowerCase()}`);
          paint();
        } catch (e) {
          statusSeg.set(f.status);
          toast(e.message, 'error');
        }
      },
    });

    async function send() {
      replyError.hidden = true;
      sendBtn.disabled = true;
      sheet.busy = true;
      try {
        f = (await post(`/feedback/${f.id}/reply`, { message: reply.value.trim() })).item;
        changed = true;
        reply.value = '';
        toast('Reply sent to their notifications');
        paint();
      } catch (e) {
        replyError.textContent = e.message;
        replyError.hidden = false;
      } finally {
        sheet.busy = false;
        paintCount();
      }
    }

    function paint() {
      statusSeg.set(f.status);
      const meta = [fmtDateTime(f.at), deviceText(f), f.role ? f.role[0].toUpperCase() + f.role.slice(1) : ''].filter(Boolean).join(' · ');
      sheet.render({
        head: h('div', { class: 'fb-head' }, sender(f), h('div', { class: 'badge-row' }, categoryBadge(f.category), statusBadge(f.status))),
        body: h(
          'div',
          { class: 'stack' },
          h('div', { class: 'fb-message' }, h('p', { class: 'fb-message-text' }, f.message), h('p', { class: 'fb-meta' }, meta)),
          f.reply
            ? h(
                'div',
                { class: 'fb-reply' },
                h('p', { class: 'fb-reply-head' }, icon('send', 14), h('span', null, `Your team replied ${relTime(f.repliedAt)}${f.repliedBy ? ` (${f.repliedBy})` : ''}`)),
                h('p', { class: 'fb-message-text' }, f.reply),
              )
            : null,
          h('div', { class: 'field' }, h('span', { class: 'field-title' }, 'Status'), statusSeg),
          f.accountDeleted
            ? h('p', { class: 'callout callout-warn' }, icon('alert', 18), h('span', null, 'This account was deleted, so a reply can’t be delivered.'))
            : h(
                'div',
                { class: 'field' },
                h('label', { for: 'fb-reply' }, f.reply ? 'Send another reply' : 'Reply'),
                reply,
                h('p', { class: 'hint hint-split' }, h('span', null, 'Arrives in their in-app notifications as “Reply to your feedback” and marks this resolved. A new reply replaces the previous one there.'), count),
                replyError,
              ),
        ),
        foot: [h('span', { class: 'sheet-foot-spacer' }), btn('Close', { onclick: () => sheet.close(changed) }), f.accountDeleted ? null : sendBtn],
      });
      paintCount();
    }

    paint();
    // Opening a new message marks it read (quietly; not audited).
    if (f.status === 'new') {
      patch(`/feedback/${f.id}`, { status: 'read' })
        .then((r) => {
          f = r.item;
          changed = true;
          if (!sheet.busy) {
            statusSeg.set(f.status);
            sheet.render({ head: h('div', { class: 'fb-head' }, sender(f), h('div', { class: 'badge-row' }, categoryBadge(f.category), statusBadge(f.status))) });
          }
        })
        .catch(() => {});
    }
    sheet.closed.then(() => changed && refreshAll());
  }

  function change(p) {
    Object.assign(state, p);
    if (!('page' in p)) state.page = 1;
    replaceQuery('/feedback', { ...state, status: state.status === 'new' ? '' : state.status, page: state.page > 1 ? state.page : '' });
    region.refresh();
  }

  const tabs = segmented({ label: 'Show', options: STATUS_TABS, value: state.status, onChange: (v) => change({ status: v }) });
  const search = searchBox({ placeholder: 'Search messages, names or email', value: state.q, onInput: (q) => change({ q }) });
  const topic = dropdown({ options: CATEGORIES, value: state.category, ariaLabel: 'Topic', onChange: (v) => change({ category: v }) });
  const filters = h('div', { class: 'page-filters' }, search, topic);

  stats.refresh();
  region.refresh();
  const head = pageHeader({ title: 'Feedback', subtitle: 'Problems, ideas and questions people send from the app. Reply and it reaches them in the app.', actions: filters });
  head.append(h('div', { class: 'page-tabs' }, tabs));
  const el = h('div', null, head, h('div', { class: 'stack-lg' }, stats, card({ className: 'card-flush' }, region)));
  el.destroy = () => {
    stats.dispose();
    region.dispose();
  };
  return el;
}
