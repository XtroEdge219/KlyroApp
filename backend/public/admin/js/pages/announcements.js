import { dropdown } from '../dropdown.js';
import { get, post } from '../api.js';
import { asyncRegion, avatar, btn, card, confirmDialog, emptyState, pageHeader, pager, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtDateTime, plural } from '../format.js';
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

export default function announcementsPage({ query = {} } = {}) {
  const form = { title: '', body: '', audience: 'all', user: null };
  let page = 1;

  const title = h('input', { id: 'ann-title', class: 'input', maxlength: 120, placeholder: 'e.g. New: flashcards from your notes', oninput: (e) => { form.title = e.target.value; sync(); } });
  const body = h('textarea', { id: 'ann-body', class: 'input', rows: 4, maxlength: 1000, placeholder: 'What should people know?', oninput: (e) => { form.body = e.target.value; sync(); } });
  const audience = dropdown({ id: 'ann-aud', options: AUDIENCES, value: form.audience, block: true, onChange: (v) => { form.audience = v; form.user = null; pickerInput.value = ''; results.replaceChildren(); chosen.replaceChildren(); sync(); } });
  const reach = h('p', { class: 'hint', role: 'status' });
  const sendBtn = h('button', { class: 'btn btn-primary', type: 'submit', disabled: true }, icon('send', 18), h('span', null, 'Send announcement'), icon('arrowRight', 18));
  const count = h('span', { class: 'hint' });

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
    const ready = form.title.trim().length > 0 && (form.audience !== 'user' || form.user);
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

  const history = asyncRegion({
    label: 'Loading announcements…',
    load: () => get('/announcements', { page }),
    emptyWhen: (d) => d.total === 0,
    empty: () => emptyState({ iconName: 'megaphone', title: 'Nothing sent yet', text: 'Announcements you send show up here.' }),
    view: (d) =>
      h(
        'div',
        null,
        h(
          'ul',
          { class: 'sent-list' },
          d.items.map((a) =>
            h(
              'li',
              null,
              h('span', { class: 'timeline-dot' }),
              h('div', { class: 'sent-main' }, h('p', { class: 'timeline-text' }, h('strong', null, a.title)), a.body ? h('p', { class: 'timeline-body' }, a.body) : null, h('p', { class: 'timeline-meta' }, `${audienceLabel(a.audience)} · ${plural(a.recipients, 'recipient')} · ${a.admin} · ${fmtDateTime(a.at)}`)),
              h(
                'div',
                { class: 'sent-actions' },
                btn('Duplicate', { variant: 'ghost', size: 'sm', icon: 'copy', title: 'Start a new announcement from this one', onclick: () => duplicate(a) }),
                actionMenu({
                  label: `More actions for “${a.title}”`,
                  items: [
                    { label: 'Duplicate', icon: 'copy', onSelect: () => duplicate(a) },
                    'separator',
                    { label: 'Copy title', icon: 'copy', onSelect: () => copyText(a.title, 'Title copied') },
                    { label: 'Copy message', icon: 'copy', disabled: !a.body, onSelect: () => copyText(a.body, 'Message copied') },
                  ],
                }),
              ),
            ),
          ),
        ),
        pager(d, (p) => { page = p; history.refresh(); }, 'announcements'),
      ),
  });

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
        confirmDialog({
          title: 'Send this announcement?',
          message: `“${form.title.trim()}” will be delivered to ${plural(recipients, 'person', 'people')}. It can’t be recalled.`,
          confirmLabel: 'Send now',
          onConfirm: () => post('/announcements', { title: form.title.trim(), body: form.body.trim(), audience: form.audience, userId: form.user?.id }),
        }).then((ok) => {
          if (!ok) return;
          toast('Announcement sent');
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
    h('div', { class: 'btn-row' }, sendBtn),
  );

  history.refresh();
  sync();
  const el = h(
    'div',
    null,
    pageHeader({ title: 'Announcements', subtitle: 'Send a message to people’s in-app notifications. It appears the next time their app loads.' }),
    h('div', { class: 'grid-2 grid-top' }, h('div', { class: 'stack-lg' }, card({ title: 'New announcement', actions: h('span', { class: 'card-glyph', 'aria-hidden': 'true' }, icon('send', 20)) }, formEl), card({ title: 'Preview', subtitle: 'How it appears in the app' }, preview)), card({ title: 'Sent', subtitle: 'Newest first' }, history)),
  );
  el.destroy = () => history.dispose();
  // "Send announcement" on the Overview opens here ready to type (after the router has focused <main>).
  if (query.compose) {
    replaceQuery('/announcements', {});
    setTimeout(() => title.isConnected && title.focus(), 0);
  }
  return el;
}
