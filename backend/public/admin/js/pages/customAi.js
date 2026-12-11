import { del, get, post } from '../api.js';
import { asyncRegion, avatar, badge, btn, card, confirmDialog, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtDateTime, relTime } from '../format.js';

// Custom AI access (AI settings page): which accounts may save their own AI model through the API, and the models
// they saved. Emails granted here sit next to the server's CUSTOM_AI_EMAILS and the panel admins (both read-only).

const ROLE = { student: 'Student', teacher: 'Teacher' };

function personCell(p) {
  const a = p.account;
  const text = h('span', { class: 'user-cell-text' }, h('strong', null, a?.name || p.email.split('@')[0]), h('span', null, p.email));
  return a ? h('a', { class: 'user-cell', href: `#/users/${a.id}` }, avatar(a.name, p.email, 28), text) : h('span', { class: 'user-cell' }, avatar('', p.email, 28), text);
}

function accountBadge(p) {
  if (!p.account) return badge('No account yet', 'neutral');
  if (p.account.suspended) return badge('Suspended', 'danger', 'ban');
  return badge(ROLE[p.account.role] ?? p.account.role, 'neutral');
}

export function customAiCard() {
  let view = null;
  const region = asyncRegion({
    label: 'Loading custom AI access…',
    load: () => get('/custom-ai'),
    view: (d) => {
      view = d;
      return body(d);
    },
  });

  /** Runs a change that answers with the refreshed view, then repaints. */
  async function apply(fn, message) {
    try {
      const d = await fn();
      toast(message);
      view = d;
      region.replaceChildren(body(d));
      return true;
    } catch (e) {
      toast(e.message, 'error');
      return false;
    }
  }

  const done = (ok, message) => {
    if (!ok) return;
    toast(message);
    region.refresh();
  };

  const revoke = (p) =>
    confirmDialog({
      title: `Take custom AI away from ${p.email}?`,
      message: 'They can no longer save their own model. A model they already saved stops being used and their AI requests go to the built-in AI.',
      confirmLabel: 'Revoke access',
      danger: true,
      onConfirm: () => del('/custom-ai/access', { email: p.email }),
    }).then((ok) => done(ok, 'Access revoked'));

  const disable = (m) =>
    confirmDialog({
      title: 'Switch this model off?',
      message: `${m.email}’s AI requests go back to the built-in AI. The saved details stay, so they can switch it on again.`,
      confirmLabel: 'Switch off',
      onConfirm: () => post(`/custom-ai/models/${m.userId}/disable`),
    }).then((ok) => done(ok, 'Model switched off'));

  const remove = (m) =>
    confirmDialog({
      title: 'Delete this saved model?',
      message: `The model details and the encrypted API key ${m.email} saved are deleted. Their AI requests go to the built-in AI.`,
      confirmLabel: 'Delete model',
      danger: true,
      onConfirm: () => del(`/custom-ai/models/${m.userId}`),
    }).then((ok) => done(ok, 'Saved model deleted'));

  function grantForm() {
    const input = h('input', { class: 'input', type: 'email', name: 'email', placeholder: 'name@school.edu', autocomplete: 'off', spellcheck: 'false', required: true, 'aria-label': 'Email to allow' });
    const submit = btn('Allow', { variant: 'primary', icon: 'plus', type: 'submit' });
    const form = h('form', { class: 'cai-grant', novalidate: true }, input, submit);
    form.addEventListener('submit', async (e) => {
      e.preventDefault();
      const email = input.value.trim().toLowerCase();
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
        toast('Enter a full email address.', 'error');
        input.focus();
        return;
      }
      if (view?.granted.some((p) => p.email === email)) {
        toast('That email already has access.');
        return;
      }
      submit.disabled = true;
      const ok = await apply(() => post('/custom-ai/access', { email }), `${email} can now use custom AI`);
      submit.disabled = false;
      if (ok) input.value = '';
    });
    return form;
  }

  function body(d) {
    const granted = d.granted.length
      ? h(
          'ul',
          { class: 'cai-list' },
          d.granted.map((p) =>
            h('li', { class: 'cai-row' }, personCell(p), accountBadge(p), btn('', { variant: 'ghost', size: 'sm', icon: 'x', ariaLabel: `Revoke custom AI for ${p.email}`, title: 'Revoke', onclick: () => revoke(p) })),
          ),
        )
      : h('p', { class: 'muted' }, 'No one has been allowed here yet.');

    const fixed = [...d.env.map((p) => ({ ...p, note: 'Server setting' })), ...d.admins.filter((e) => !d.env.some((p) => p.email === e)).map((email) => ({ email, account: null, note: 'Panel admin' }))];
    const also = fixed.length
      ? h(
          'ul',
          { class: 'cai-list' },
          fixed.map((p) => h('li', { class: 'cai-row' }, personCell(p), badge(p.note, p.note === 'Panel admin' ? 'brand' : 'neutral'))),
        )
      : null;

    const models = d.models.length
      ? h(
          'ul',
          { class: 'cai-list' },
          d.models.map((m) =>
            h(
              'li',
              { class: 'cai-row' },
              h(
                'a',
                { class: 'user-cell', href: `#/users/${m.userId}` },
                avatar(m.name, m.email, 28),
                h('span', { class: 'user-cell-text' }, h('strong', null, `${m.provider} · ${m.model}`), h('span', { title: m.baseUrl }, `${m.email} · saved ${relTime(m.updatedAt)}`)),
              ),
              m.enabled ? badge('In use', 'success', 'check') : badge('Off', 'neutral'),
              m.enabled ? btn('Switch off', { size: 'sm', onclick: () => disable(m) }) : null,
              btn('', { variant: 'ghost', size: 'sm', icon: 'trash', ariaLabel: `Delete ${m.email}’s saved model`, title: 'Delete', onclick: () => remove(m) }),
            ),
          ),
        )
      : h('p', { class: 'muted' }, 'No one has saved their own model.');

    return h(
      'div',
      { class: 'stack' },
      h('p', { class: 'hint' }, 'These accounts may save their own AI model and key through the API; their quizzes and chat then use it instead of the built-in AI. The current app has no screen for this, so access mostly matters for testing.'),
      grantForm(),
      h('h3', { class: 'subhead' }, 'Allowed here'),
      granted,
      d.updatedAt ? h('p', { class: 'hint' }, `Last changed ${fmtDateTime(d.updatedAt)}${d.updatedBy ? ` by ${d.updatedBy}` : ''}.`) : null,
      also ? h('h3', { class: 'subhead' }, 'Always allowed') : null,
      also ? h('p', { class: 'hint' }, 'Emails in CUSTOM_AI_EMAILS on the server, and active panel admins. Change these on the server or in Admins & security.') : null,
      also,
      h('h3', { class: 'subhead' }, `Saved models (${d.models.length})`),
      models,
    );
  }

  region.refresh();
  const el = card({ title: 'Custom AI access', subtitle: 'Who may bring their own AI model', actions: btn('', { size: 'sm', icon: 'refresh', ariaLabel: 'Refresh custom AI access', title: 'Refresh', onclick: () => region.refresh() }) }, region);
  el.destroy = () => region.dispose();
  return el;
}
