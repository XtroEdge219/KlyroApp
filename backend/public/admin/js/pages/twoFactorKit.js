import { post } from '../api.js';
import { btn, copyButton, formDialog, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { qrSvg } from '../qr.js';

// Two-step sign-in pieces shared by the first-sign-in setup screen and the Admins & security page.

/** "ABCD EFGH …" — the base32 key in groups of four, easier to type into an app by hand. */
const groupKey = (secret) => secret.replace(/(.{4})/g, '$1 ').trim();

/**
 * The setup flow: scan the QR code (or type the key), confirm a code, then save the recovery codes.
 * Calls onDone() after the admin confirms they saved the codes, onCancel() if given and they back out.
 */
export function twoFactorSetup({ onDone, onCancel }) {
  const root = h('div', { class: 'tf-setup', 'aria-live': 'polite' }, h('div', { class: 'tf-loading' }, h('span', { class: 'spinner spinner-sm', 'aria-hidden': 'true' }), 'Preparing your QR code…'));
  start();

  async function start() {
    let s;
    try {
      s = await post('/auth/2fa/setup');
    } catch (e) {
      root.replaceChildren(
        h('p', { class: 'form-error', role: 'alert' }, e.message),
        h('div', { class: 'btn-row' }, btn('Try again', { icon: 'refresh', onclick: start }), onCancel ? btn('Cancel', { variant: 'ghost', onclick: onCancel }) : null),
      );
      return;
    }
    root.replaceChildren(scanStep(s));
  }

  function scanStep(s) {
    const error = h('p', { class: 'form-error', role: 'alert', hidden: true });
    const code = h('input', { id: 'tf-code', class: 'input input-code', inputmode: 'numeric', autocomplete: 'one-time-code', maxlength: 7, required: true, spellcheck: 'false', placeholder: '123 456' });
    const submit = h('button', { class: 'btn btn-primary', type: 'submit' }, icon('shield', 18), h('span', null, 'Turn on two-step sign-in'));
    const form = h(
      'form',
      {
        class: 'stack',
        onsubmit: async (e) => {
          e.preventDefault();
          if (submit.disabled) return;
          error.hidden = true;
          submit.disabled = true;
          submit.prepend(h('span', { class: 'spinner spinner-sm', 'aria-hidden': 'true' }));
          try {
            const r = await post('/auth/2fa/enable', { code: code.value });
            root.replaceChildren(recoveryCodesView(r.recoveryCodes, { onDone, doneLabel: 'Done' }));
          } catch (err) {
            error.textContent = err.message;
            error.hidden = false;
            code.value = '';
            code.focus();
          } finally {
            submit.disabled = false;
            submit.querySelector('.spinner')?.remove();
          }
        },
      },
      h('div', { class: 'field' }, h('label', { for: 'tf-code' }, '3. Enter the 6-digit code it shows'), code),
      error,
      h('div', { class: 'btn-row' }, submit, onCancel ? btn('Cancel', { variant: 'ghost', onclick: onCancel }) : null),
    );
    setTimeout(() => code.isConnected && code.focus(), 0);
    return h(
      'div',
      { class: 'tf-grid' },
      h('div', { class: 'tf-qr' }, qrSvg(s.otpauthUrl, { label: 'QR code for your authenticator app' })),
      h(
        'div',
        { class: 'stack' },
        h(
          'ol',
          { class: 'tf-steps' },
          h('li', null, h('strong', null, '1. Open an authenticator app'), h('span', null, 'Google Authenticator, Microsoft Authenticator, 1Password or any app that supports TOTP codes.')),
          h('li', null, h('strong', null, '2. Scan this QR code'), h('span', null, 'Can’t scan? Choose “Enter a setup key” and type:'), h('span', { class: 'copy-row' }, h('code', { class: 'mono tf-key' }, groupKey(s.secret)), copyButton(s.secret, 'Copy setup key'))),
        ),
        form,
      ),
    );
  }

  return root;
}

/** The one-time list of recovery codes with copy and download, and a "saved them" check before continuing. */
export function recoveryCodesView(codes, { onDone, doneLabel = 'Done' }) {
  const text = `StudyBuddy Admin recovery codes\nEach code works once. Keep them somewhere safe.\n\n${codes.join('\n')}\n`;
  const saved = h('input', { type: 'checkbox', id: 'tf-saved' });
  const done = btn(doneLabel, { variant: 'primary', icon: 'check', disabled: true, onclick: () => onDone?.() });
  saved.addEventListener('change', () => {
    done.disabled = !saved.checked;
  });
  const download = () => {
    const url = URL.createObjectURL(new Blob([text], { type: 'text/plain' }));
    const a = h('a', { href: url, download: 'studybuddy-admin-recovery-codes.txt' });
    document.body.append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 2000);
  };
  const copyAll = async () => {
    try {
      await navigator.clipboard.writeText(text);
      toast('Recovery codes copied');
    } catch {
      toast('Copy isn’t available in this browser. Download them instead.', 'error');
    }
  };
  return h(
    'div',
    { class: 'stack' },
    h('div', { class: 'callout callout-ok', role: 'status' }, icon('circleCheck', 18), h('p', null, h('strong', null, 'Two-step sign-in is on. '), 'Save these recovery codes now: they are shown only once.')),
    h('p', { class: 'muted' }, 'If you lose your phone, sign in with one of these instead of a code from the app. Each one works once.'),
    h('ul', { class: 'tf-codes', 'aria-label': 'Recovery codes' }, codes.map((c) => h('li', null, h('code', { class: 'mono' }, c)))),
    h('div', { class: 'btn-row' }, btn('Copy all', { icon: 'copy', onclick: copyAll }), btn('Download .txt', { icon: 'download', onclick: download })),
    h('label', { class: 'check', for: 'tf-saved' }, saved, h('span', null, 'I saved my recovery codes somewhere safe')),
    h('div', { class: 'btn-row' }, done),
  );
}

/** Asks for the password and a current code (or a recovery code), then posts them to [path]. Resolves to the response, or null. */
export async function confirmWithCode({ title, description, submitLabel, path, danger = false }) {
  let result = null;
  const ok = await formDialog({
    title,
    description,
    danger,
    submitLabel,
    fields: [
      { name: 'password', label: 'Your password', type: 'password', required: true, autocomplete: 'current-password' },
      { name: 'code', label: 'Code from your authenticator app', required: true, autocomplete: 'one-time-code', hint: 'Or one of your recovery codes.' },
    ],
    onSubmit: async (v) => {
      result = await post(path, v);
    },
  });
  return ok ? result : null;
}

/** A modal that shows a value once (a temporary password), with copy. */
export function showOnce({ title, message, value, label }) {
  return formDialog({
    title,
    description: message,
    submitLabel: 'I’ve copied it',
    children: h('div', { class: 'once-box' }, h('span', { class: 'once-label' }, label), h('span', { class: 'copy-row' }, h('code', { class: 'mono once-value' }, value), copyButton(value, `Copy ${label.toLowerCase()}`))),
    onSubmit: () => {},
  });
}
