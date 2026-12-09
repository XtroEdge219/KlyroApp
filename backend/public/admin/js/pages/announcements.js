import { dropdown } from '../dropdown.js';
import { del, get, post } from '../api.js';
import { asyncRegion, avatar, badge, btn, card, confirmDialog, emptyState, pageHeader, pager, segmented, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtDateTime, plural, relTime } from '../format.js';
import { actionMenu } from '../menu.js';
import { replaceQuery } from '../router.js';

async function copyText(text, done) {
  try {
    await navigator.clipboard.writeText(text);
    toast(done);
  } catch {
    toast('Copy isn’t available in this browser.', 'error');
  }
}

const AUDIENCES = [
  { value: 'all', label: 'Everyone' },
  { value: 'students', label: 'All students' },
  { value: 'teachers', label: 'All teachers' },
  { value: 'free', label: 'People on the Free plan' },
  { value: 'trial', label: 'People on a trial' },
  { value: 'paid', label: 'Paid subscribers' },
  { value: 'user', label: 'One person' },
];
const audienceLabel = (v) => AUDIENCES.find((a) => a.value === v)?.label ?? v;

const STATUS_FILTERS = [
  { value: '', label: 'All' },
  { value: 'scheduled', label: 'Scheduled' },
  { value: 'sent', label: 'Sent' },
  { value: 'cancelled', label: 'Cancelled' },
];
const STATUS_BADGE = {
  scheduled: () => badge('Scheduled', 'info', 'clock'),
  sent: () => badge('Sent', 'success', 'check'),
  cancelled: () => badge('Cancelled', 'neutral', 'x'),
};

/** A Date as the value of an <input type="datetime-local"> (local time, minutes). */
function localInputValue(d) {
  const p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
}
const MAX_SCHEDULE_DAYS = 90; // same limit as the server
const timeZone = (() => {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone;
  } catch {
    return '';
  }
})();

export default function announcementsPage({ query = {} } = {}) {
  const form = { title: '', body: '', audience: 'all', user: null, when: 'now', at: '' };
  let page = 1;
  let statusFilter = '';

  const title = h('input', { id: 'ann-title', class: 'input', maxlength: 120, placeholder: 'e.g. New: flashcards from your notes', oninput: (e) => { form.title = e.target.value; sync(); } });
  const body = h('textarea', { id: 'ann-body', class: 'input', rows: 4, maxlength: 1000, placeholder: 'What should people know?', oninput: (e) => { form.body = e.target.value; sync(); } });
  const audience = dropdown({ id: 'ann-aud', options: AUDIENCES, value: form.audience, block: true, onChange: (v) => { form.audience = v; form.user = null; pickerInput.value = ''; results.replaceChildren(); chosen.replaceChildren(); sync(); } });
  const reach = h('p', { class: 'hint', role: 'status' });
  const sendBtn = h('button', { class: 'btn btn-primary', type: 'submit', disabled: true });
  const count = h('span', { class: 'hint' });

  // When: now, or a date and time up to 90 days ahead (the maintenance job sends it within a few minutes of that time).
  const atInput = h('input', {
    id: 'ann-at', class: 'input', type: 'datetime-local', required: false,
    oninput: (e) => { form.at = e.target.value; sync(); },
  });
  const atHint = h('p', { class: 'hint' });
  const atField = h('div', { class: 'field', hidden: true }, h('label', { for: 'ann-at' }, 'Send on'), atInput, atHint);
  const when = segmented({
    label: 'When to send',
    value: form.when,
    options: [{ value: 'now', label: 'Send now' }, { value: 'later', label: 'Schedule' }],
    onChange: (v) => {
      form.when = v;
      if (v === 'later' && !form.at) {
        // default: tomorrow at 09:00 local time
        const d = new Date();
        d.setDate(d.getDate() + 1);
        d.setHours(9, 0, 0, 0);
        form.at = atInput.value = localInputValue(d);
      }
      sync();
      if (v === 'later') atInput.focus();
    },
  });
  /** The chosen send time, or null with a reason in atHint. */
  function scheduledTime() {
    if (form.when !== 'later') return null;
    const at = form.at ? new Date(form.at) : null;
    if (!at || Number.isNaN(at.getTime())) return { error: 'Choose a date and time.' };
    if (at.getTime() < Date.now() + 60_000) return { error: 'Pick a time in the future. To send it straight away, choose “Send now”.' };
    if (at.getTime() > Date.now() + MAX_SCHEDULE_DAYS * 86_400_000) return { error: `Announcements can be scheduled up to ${MAX_SCHEDULE_DAYS} days ahead.` };
    return { at };
  }

  // "One person" picker
  const results = h('ul', { class: 'picker-results' });
  const chosen = h('div', { class: 'picker-chosen' });
  let pickTimer;
  const pickerInput = h('input', {
    id: 'ann-user', class: 'input', type: 'search', placeholder: 'Search by name or email', autocomplete: 'off',
    oninput: (e) => {
      clearTimeout(pickTimer);
      const q = e.target.value.trim();
      pickTimer = setTimeout(async () => {
        results.replaceChildren();
        if (q.length < 2) return;
        try {
          const d = await get('/users', { q, pageSize: 6 });
          if (d.items.length === 0) results.append(h('li', { class: 'picker-none' }, 'No one found'));
          for (const u of d.items) {
            results.append(h('li', null, h('button', { type: 'button', class: 'picker-item', onclick: () => { form.user = u; pickerInput.value = ''; results.replaceChildren(); chosen.replaceChildren(h('span', { class: 'chip' }, avatar(u.name, u.email, 22), u.email, h('button', { type: 'button', class: 'chip-x', 'aria-label': 'Remove recipient', onclick: () => { form.user = null; chosen.replaceChildren(); sync(); } }, icon('x', 14)))); sync(); } }, avatar(u.name, u.email, 28), h('span', null, h('strong', null, u.name || u.email.split('@')[0]), h('small', null, u.email)))));
          }
        } catch {
          results.append(h('li', { class: 'picker-none' }, 'Search failed. Try again.'));
        }
      }, 250);
    },
  });
  const picker = h('div', { class: 'field', hidden: true }, h('label', { for: 'ann-user' }, 'Recipient'), pickerInput, results, chosen);

  let previewSeq = 0;
  let recipients = null;
  async function sync() {
    picker.hidden = form.audience !== 'user';
    count.textContent = `${form.body.length} / 1000`;
    paintPreview();
    const later = form.when === 'later';
    atField.hidden = !later;
    const now = new Date();
    atInput.min = localInputValue(new Date(now.getTime() + 2 * 60_000));
    atInput.max = localInputValue(new Date(now.getTime() + MAX_SCHEDULE_DAYS * 86_400_000));
    const sched = scheduledTime();
    atHint.classList.toggle('hint-error', Boolean(sched?.error));
    atHint.textContent = sched?.error ?? (sched ? `${fmtDateTime(sched.at.toISOString())} (${relTime(sched.at.toISOString())})${timeZone ? `, ${timeZone} time` : ''}. People who match the audience then receive it.` : '');
    sendBtn.replaceChildren(icon(later ? 'clock' : 'send', 18), h('span', null, later ? 'Schedule announcement' : 'Send announcement'), icon('arrowRight', 18));
    const ready = form.title.trim().length > 0 && (form.audience !== 'user' || form.user) && !sched?.error;
    const seq = ++previewSeq;
    if (form.audience === 'user' && !form.user) {
      recipients = null;
      reach.textContent = 'Choose who should receive this.';
    } else {
      try {
        const r = await post('/announcements/preview', { audience: form.audience, userId: form.user?.id });
        if (seq !== previewSeq) return;
        recipients = r.recipients;
        reach.textContent = recipients === 0 ? 'No one matches right now.' : `Reaches ${plural(recipients, 'person', 'people')} (verified, active accounts).`;
      } catch (e) {
        if (seq !== previewSeq) return;
        recipients = null;
        reach.textContent = e.message;
      }
    }
    sendBtn.disabled = !(ready && recipients > 0);
  }

  function paintPreview() {
    const t = form.title.trim();
    const b = form.body.trim();
    for (const el of previewTitles) el.textContent = t || 'Your title appears here';
    for (const el of previewBodies) el.textContent = b || 'Your message appears here.';
    for (const el of [...previewTitles, ...previewBodies]) el.parentElement.classList.toggle('is-placeholder', !t && !b);
  }

  // The same text shows in the banner and in the little phone next to it.
  const previewTitle = h('strong', null);
  const previewBody = h('p', null);
  const phoneTitle = h('strong', null);
  const phoneBody = h('small', null);
  const previewTitles = [previewTitle, phoneTitle];
  const previewBodies = [previewBody, phoneBody];
  const preview = h(
    'div',
    { class: 'notif-stage', 'aria-label': 'How it looks in the app' },
    h('div', { class: 'notif-preview' }, h('span', { class: 'notif-icon' }, icon('megaphone', 18)), h('div', null, previewTitle, previewBody)),
    h(
      'div',
      { class: 'phone', 'aria-hidden': 'true' },
      h('span', { class: 'phone-notch' }),
      h('div', { class: 'phone-screen' }, h('div', { class: 'phone-notif' }, h('span', { class: 'notif-icon' }, icon('megaphone', 12)), h('div', null, phoneTitle, phoneBody))),
    ),
  );

  const scheduledCount = h('span', { class: 'hint', role: 'status' });
  const metaOf = (a) => {
    const who = `${audienceLabel(a.audience)} · ${a.admin}`;
    if (a.status === 'scheduled') return `Sends ${fmtDateTime(a.scheduledAt)} (${relTime(a.scheduledAt)}) · ${who}`;
    if (a.status === 'cancelled') return `Was due ${fmtDateTime(a.scheduledAt)} · cancelled · ${who}`;
    return `${plural(a.recipients, 'recipient')} · ${who} · ${fmtDateTime(a.sentAt ?? a.at)}${a.scheduledAt ? ' · scheduled' : ''}`;
  };
  const history = asyncRegion({
    label: 'Loading announcements…',
    load: () => get('/announcements', { page, status: statusFilter || undefined }),
    emptyWhen: (d) => d.total === 0,
    empty: (d) => {
      paintScheduledCount(d.scheduled);
      return statusFilter
        ? emptyState({ iconName: 'megaphone', title: `No ${statusFilter} announcements`, text: statusFilter === 'scheduled' ? 'Choose “Schedule” in the form to send one later.' : 'Try another filter.' })
        : emptyState({ iconName: 'megaphone', title: 'Nothing sent yet', text: 'Announcements you send or schedule show up here.' });
    },
    view: (d) => {
      paintScheduledCount(d.scheduled);
      return h(
        'div',
        null,
        h(
          'ul',
          { class: 'sent-list' },
          d.items.map((a) =>
            h(
              'li',
              { class: `sent-${a.status}` },
              h('span', { class: 'timeline-dot' }),
              h(
                'div',
                { class: 'sent-main' },
                h('p', { class: 'sent-title' }, h('strong', null, a.title), STATUS_BADGE[a.status]?.() ?? null),
                a.body ? h('p', { class: 'timeline-body' }, a.body) : null,
                h('p', { class: 'timeline-meta' }, metaOf(a)),
              ),
              h(
                'div',
                { class: 'sent-actions' },
                a.status === 'scheduled'
                  ? btn('Cancel', { variant: 'ghost', size: 'sm', icon: 'x', title: 'Cancel this scheduled announcement', onclick: () => cancel(a) })
                  : btn('Duplicate', { variant: 'ghost', size: 'sm', icon: 'copy', title: 'Start a new announcement from this one', onclick: () => duplicate(a) }),
                actionMenu({
                  label: `More actions for “${a.title}”`,
                  items: [
                    { label: 'Duplicate', icon: 'copy', onSelect: () => duplicate(a) },
                    a.status === 'scheduled' ? { label: 'Cancel sending', icon: 'x', danger: true, onSelect: () => cancel(a) } : null,
                    'separator',
                    { label: 'Copy title', icon: 'copy', onSelect: () => copyText(a.title, 'Title copied') },
                    { label: 'Copy message', icon: 'copy', disabled: !a.body, onSelect: () => copyText(a.body, 'Message copied') },
                  ].filter(Boolean),
                }),
              ),
            ),
          ),
        ),
        pager(d, (p) => { page = p; history.refresh(); }, 'announcements'),
      );
    },
  });
  function paintScheduledCount(n) {
    scheduledCount.textContent = n ? `${plural(n, 'announcement')} waiting to send` : '';
    scheduledCount.hidden = !n;
  }
  const statusTabs = segmented({
    label: 'Show',
    value: statusFilter,
    options: STATUS_FILTERS,
    onChange: (v) => {
      statusFilter = v;
      page = 1;
      history.refresh();
    },
  });

  async function cancel(a) {
    const ok = await confirmDialog({
      title: 'Cancel this announcement?',
      message: `“${a.title}” was due ${fmtDateTime(a.scheduledAt)}. Nobody will receive it. You can duplicate it later to schedule it again.`,
      confirmLabel: 'Cancel announcement',
      danger: true,
      onConfirm: () => del(`/announcements/${a.id}`),
    });
    if (ok) {
      toast('Announcement cancelled');
      history.refresh();
    }
  }

  // Start a new draft from a sent one. "One person" can't be restored (the recipient isn't kept), so it asks again.
  async function duplicate(a) {
    if (form.title.trim() || form.body.trim()) {
      const ok = await confirmDialog({ title: 'Replace your draft?', message: 'What you have typed in the form will be replaced by this announcement.', confirmLabel: 'Replace draft', onConfirm: () => {} });
      if (!ok) return;
    }
    form.title = a.title;
    form.body = a.body ?? '';
    form.user = null;
    pickerInput.value = '';
    results.replaceChildren();
    chosen.replaceChildren();
    form.audience = a.audience;
    audience.value = a.audience;
    form.when = 'now';
    form.at = atInput.value = '';
    when.set('now');
    title.value = form.title;
    body.value = form.body;
    sync();
    formEl.scrollIntoView({ block: 'center', behavior: 'smooth' });
    title.focus({ preventScroll: true });
    toast('Copied into the form. Edit it, then send.');
  }

  const formEl = h(
    'form',
    {
      class: 'stack',
      onsubmit: (e) => {
        e.preventDefault();
        const sched = scheduledTime();
        if (sched?.error) return;
        const at = sched?.at;
        const payload = { title: form.title.trim(), body: form.body.trim(), audience: form.audience, userId: form.user?.id, scheduledAt: at ? at.toISOString() : undefined };
        confirmDialog({
          title: at ? 'Schedule this announcement?' : 'Send this announcement?',
          message: at
            ? `“${payload.title}” will be sent ${fmtDateTime(at.toISOString())} (${relTime(at.toISOString())}) to ${form.audience === 'user' ? form.user.email : `everyone in “${audienceLabel(form.audience)}” at that time (${plural(recipients, 'person', 'people')} right now)`}. You can cancel it until then.`
            : `“${payload.title}” will be delivered to ${plural(recipients, 'person', 'people')}. It can’t be recalled.`,
          confirmLabel: at ? 'Schedule' : 'Send now',
          onConfirm: () => post('/announcements', payload),
        }).then((ok) => {
          if (!ok) return;
          toast(at ? `Scheduled for ${fmtDateTime(at.toISOString())}` : 'Announcement sent');
          form.title = form.body = '';
          title.value = body.value = '';
          page = 1;
          sync();
          history.refresh();
        });
      },
    },
    h('div', { class: 'field' }, h('label', { for: 'ann-aud' }, 'Send to'), audience),
    picker,
    reach,
    h('div', { class: 'field' }, h('label', { for: 'ann-title' }, 'Title'), title),
    h('div', { class: 'field' }, h('label', { for: 'ann-body' }, 'Message', h('span', { class: 'optional' }, ' (optional)')), body, count),
    h('div', { class: 'field' }, h('span', { class: 'field-title' }, 'When'), when),
    atField,
    h('div', { class: 'btn-row' }, sendBtn),
  );

  history.refresh();
  sync();
  const el = h(
    'div',
    null,
    pageHeader({ title: 'Announcements', subtitle: 'Send a message to people’s in-app notifications, now or at a set time. It appears the next time their app loads.' }),
    h('div', { class: 'grid-2 grid-top' }, h('div', { class: 'stack-lg' }, card({ title: 'New announcement', actions: h('span', { class: 'card-glyph', 'aria-hidden': 'true' }, icon('send', 20)) }, formEl), card({ title: 'Preview', subtitle: 'How it appears in the app' }, preview)), card({ title: 'History', subtitle: 'Scheduled first, then newest' }, h('div', { class: 'stack' }, h('div', { class: 'history-bar' }, statusTabs, scheduledCount), history))),
  );
  el.destroy = () => history.dispose();
  // "Send announcement" on the Overview opens here ready to type (after the router has focused <main>).
  if (query.compose) {
    replaceQuery('/announcements', {});
    setTimeout(() => title.isConnected && title.focus(), 0);
  }
  return el;
}
