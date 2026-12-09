import { post, setToken } from '../api.js';
import { btn } from '../components.js';
import { h, icon } from '../dom.js';
import { twoFactorSetup } from './twoFactorKit.js';

/**
 * What an admin must finish before the panel opens: a new password (after an invite or a reset) and/or
 * two-step sign-in (when the panel requires it). The API refuses everything else until both are done.
 * steps: ['password', 'twoFactor'] in order. Calls onDone(admin) at the end, onSignOut() from the link.
 */
export default function setupPage({ admin, steps, onDone, onSignOut }) {
  const body = h('div', { class: 'setup-body' });
  const title = h('h1', null);
  const sub = h('p', { class: 'page-sub' });
  const progress = h('p', { class: 'setup-progress' });
  let index = 0;

  function show() {
    const step = steps[index];
    progress.textContent = steps.length > 1 ? `Step ${index + 1} of ${steps.length}` : '';
    progress.hidden = steps.length < 2;
    if (step === 'password') {
      title.textContent = 'Choose your own password';
      sub.textContent = 'You signed in with a temporary password. Pick a new one only you know before you continue.';
      body.replaceChildren(passwordForm());
    } else {
      title.textContent = 'Turn on two-step sign-in';
      sub.textContent = 'Every admin needs a code from an authenticator app when signing in. It takes about a minute.';
      body.replaceChildren(twoFactorSetup({ onDone: next }));
    }
  }

  function next() {
    index++;
    if (index < steps.length) show();
    else onDone(admin);
  }

  function passwordForm() {
    const error = h('p', { class: 'form-error', role: 'alert', hidden: true });
    const current = h('input', { id: 'su-current', class: 'input', type: 'password', autocomplete: 'current-password', required: true });
    const fresh = h('input', { id: 'su-new', class: 'input', type: 'password', autocomplete: 'new-password', required: true, minlength: 8 });
    const again = h('input', { id: 'su-again', class: 'input', type: 'password', autocomplete: 'new-password', required: true });
    const submit = h('button', { class: 'btn btn-primary btn-block', type: 'submit' }, h('span', null, 'Save password and continue'), icon('arrowRight', 16));
    const form = h(
      'form',
      {
        class: 'stack',
        onsubmit: async (e) => {
          e.preventDefault();
          error.hidden = true;
          if (fresh.value !== again.value) {
            error.textContent = 'The two new passwords don’t match.';
            error.hidden = false;
            again.focus();
            return;
          }
          submit.disabled = true;
          submit.prepend(h('span', { class: 'spinner spinner-sm', 'aria-hidden': 'true' }));
          try {
            const r = await post('/auth/password', { currentPassword: current.value, newPassword: fresh.value });
            setToken(r.token);
            admin = r.admin;
            next();
          } catch (err) {
            error.textContent = err.message;
            error.hidden = false;
          } finally {
            submit.disabled = false;
            submit.querySelector('.spinner')?.remove();
          }
        },
      },
      h('div', { class: 'field' }, h('label', { for: 'su-current' }, 'Temporary password'), current, h('p', { class: 'hint' }, 'The one you just signed in with.')),
      h('div', { class: 'field' }, h('label', { for: 'su-new' }, 'New password'), fresh, h('p', { class: 'hint' }, 'At least 8 characters.')),
      h('div', { class: 'field' }, h('label', { for: 'su-again' }, 'New password again'), again),
      error,
      submit,
    );
    setTimeout(() => current.isConnected && current.focus(), 0);
    return form;
  }

  show();
  return h(
    'main',
    { class: 'setup' },
    h(
      'div',
      { class: 'setup-card' },
      h('div', { class: 'brand' }, h('img', { class: 'brand-mark', src: '/admin/logo.png', alt: '', width: '32', height: '32' }), h('span', null, 'StudyBuddy'), h('span', { class: 'brand-tag' }, 'Admin')),
      h('div', { class: 'setup-head' }, progress, title, sub),
      body,
      h('p', { class: 'setup-foot' }, h('span', null, `Signed in as ${admin.email}`), btn('Sign out', { variant: 'ghost', size: 'sm', icon: 'logout', onclick: onSignOut })),
    ),
  );
}
