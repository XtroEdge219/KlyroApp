import { del, get, patch, post, put } from '../api.js';
import { asyncRegion, attempt, avatar, badge, btn, card, confirmDialog, dataTable, formDialog, pageHeader, toast } from '../components.js';
import { h, icon } from '../dom.js';
import { fmtDate, fmtDateTime, plural, relTime } from '../format.js';
import { actionMenu } from '../menu.js';
import { confirmWithCode, recoveryCodesView, showOnce, twoFactorSetup } from './twoFactorKit.js';

// Admins & security: your own two-step sign-in, the admin accounts, and panel-wide rules (IP allowlist, require 2FA).

export default function securityPage() {
  let me = null; // from /auth/2fa, refreshed after every change
  let rules = null;

  // ───────── Your two-step sign-in ─────────
  const mine = asyncRegion({
    skeleton: 'form',
    label: 'Loading your sign-in settings…',
    load: async () => (me = await get('/auth/2fa')),
    view: (s) => (s.enabled ? enabledView(s) : disabledView(s)),
  });

  function disabledView(s) {
    const start = btn('Turn on two-step sign-in', {
      variant: 'primary',
      icon: 'shield',
      onclick: () => {
        const box = h('div', null, twoFactorSetup({ onDone: refreshAll, onCancel: () => mine.refresh() }));
        mine.replaceChildren(box);
      },
    });
    return h(
      'div',
      { class: 'stack' },
      h('div', { class: 'tf-status' }, h('span', { class: 'tf-status-icon tf-off' }, icon('alert', 20)), h('div', null, h('strong', null, 'Off'), h('p', { class: 'muted' }, 'Anyone with your password can sign in. Add a code from your phone so a leaked password alone is not enough.'))),
      s.required ? h('p', { class: 'callout callout-warn' }, icon('alert', 18), h('span', null, 'Two-step sign-in is required for every admin. Turn it on now.')) : null,
      h('div', { class: 'btn-row' }, start),
    );
  }

  function enabledView(s) {
    const low = s.recoveryCodesLeft <= 3;
    const newCodes = btn('New recovery codes', {
      icon: 'refresh',
      onclick: async () => {
        const r = await confirmWithCode({
          title: 'Make new recovery codes',
          description: 'Your old recovery codes stop working. Confirm it’s you first.',
          submitLabel: 'Make new codes',
          path: '/auth/2fa/recovery-codes',
        });
        if (r) mine.replaceChildren(recoveryCodesView(r.recoveryCodes, { onDone: () => mine.refresh(), doneLabel: 'Done' }));
      },
    });
    const turnOff = btn('Turn off', {
      variant: 'danger-outline',
      icon: 'x',
      disabled: s.required,
      title: s.required ? 'Required for every admin: it can’t be turned off' : undefined,
      onclick: async () => {
        const r = await confirmWithCode({
          title: 'Turn off two-step sign-in?',
          description: 'You’ll sign in with only your password again, and your recovery codes stop working.',
          submitLabel: 'Turn off',
          path: '/auth/2fa/disable',
          danger: true,
        });
        if (r) {
          toast('Two-step sign-in is off');
          refreshAll();
        }
      },
    });
    return h(
      'div',
      { class: 'stack' },
      h('div', { class: 'tf-status' }, h('span', { class: 'tf-status-icon tf-on' }, icon('shield', 20)), h('div', null, h('strong', null, 'On'), h('p', { class: 'muted' }, `Since ${fmtDate(s.enabledAt)}. Signing in asks for a code from your authenticator app.`))),
      h(
        'div',
        { class: 'mini-stats mini-stats-2' },
        h('div', { class: 'mini-stat' }, h('strong', { class: low ? 'count-warn' : null }, String(s.recoveryCodesLeft)), h('span', null, 'recovery codes left')),
        h('div', { class: 'mini-stat' }, h('strong', null, s.required ? 'Yes' : 'No'), h('span', null, 'required for all admins')),
      ),
      low ? h('p', { class: 'callout callout-warn' }, icon('alert', 18), h('span', null, s.recoveryCodesLeft ? 'Only a few recovery codes left. Make new ones.' : 'No recovery codes left. Make new ones so a lost phone can’t lock you out.')) : null,
      h('div', { class: 'btn-row' }, newCodes, turnOff),
      s.required ? h('p', { class: 'hint' }, 'It can’t be turned off while it’s required for every admin. Moving to a new phone? Ask another admin to reset it, then set it up again.') : null,
    );
  }

  // ───────── Admins ─────────
  const admins = asyncRegion({
    label: 'Loading admins…',
    load: () => get('/admins'),
    view: (d) =>
      dataTable({
        caption: 'Admins',
        rows: d.admins,
        columns: [
          {
            label: 'Admin',
            render: (a) =>
              h('span', { class: 'user-cell' }, avatar(a.name, a.email, 32), h('span', { class: 'user-cell-text' }, h('strong', null, a.name || a.email.split('@')[0], a.isYou ? h('span', { class: 'you-tag' }, 'You') : null), h('span', null, a.email))),
          },
          { label: 'Status', render: statusBadges },
          { label: 'Two-step', render: (a) => (a.twoFactor ? badge('On', 'success', 'shield') : badge('Off', 'neutral')) },
          {
            label: 'Last sign-in',
            render: (a) =>
              a.lastLoginAt
                ? h('span', { class: 'cell-2' }, h('span', { title: fmtDateTime(a.lastLoginAt) }, relTime(a.lastLoginAt)), a.lastLoginIp ? h('code', { class: 'audit-ip' }, a.lastLoginIp) : null)
                : h('span', { class: 'muted' }, 'Never'),
          },
          { label: 'Added', render: (a) => h('span', { class: 'cell-2' }, h('span', null, fmtDate(a.createdAt)), a.createdBy ? h('small', { class: 'muted' }, `by ${a.createdBy}`) : null) },
          { label: '', className: 'row-actions', render: (a) => (a.isYou ? null : rowMenu(a)) },
        ],
      }),
  });

  function statusBadges(a) {
    const list = [];
    if (a.disabled) list.push(badge('Disabled', 'danger', 'ban'));
    else list.push(badge('Active', 'success'));
    if (a.locked) list.push(badge('Locked', 'warn', 'lock'));
    if (a.mustChangePassword && !a.disabled) list.push(badge(a.lastLoginAt ? 'New password pending' : 'Invited', 'info'));
    return h('span', { class: 'badge-row' }, list);
  }

  function rowMenu(a) {
    return actionMenu({
      label: `Actions for ${a.email}`,
      items: [
        { label: 'Reset password', icon: 'key', onSelect: () => resetPassword(a) },
        { label: 'Reset two-step sign-in', icon: 'shield', disabled: !a.twoFactor, hint: a.twoFactor ? undefined : 'Two-step sign-in is off for this admin', onSelect: () => resetTwoFactor(a) },
        { label: 'Unlock sign-in', icon: 'unlock', disabled: !a.locked, hint: a.locked ? undefined : 'Not locked', onSelect: () => unlock(a) },
        'separator',
        a.disabled
          ? { label: 'Enable', icon: 'circleCheck', onSelect: () => setDisabled(a, false) }
          : { label: 'Disable', icon: 'ban', danger: true, onSelect: () => setDisabled(a, true) },
        { label: 'Remove', icon: 'trash', danger: true, onSelect: () => remove(a) },
      ],
    });
  }

  async function addAdmin() {
    let made = null;
    const ok = await formDialog({
      title: 'Add an admin',
      description: 'They get a temporary password to sign in with, then choose their own (and set up two-step sign-in if it’s required).',
      fields: [
        { name: 'email', label: 'Email', type: 'email', required: true, autocomplete: 'off' },
        { name: 'name', label: 'Name', maxlength: 80 },
      ],
      submitLabel: 'Add admin',
      onSubmit: async (v) => {
        made = await post('/admins', v);
      },
    });
    if (!ok) return;
    admins.refresh();
    await showOnce({
      title: 'Admin added',
      message: `Send ${made.admin.email} this temporary password through a channel you trust. It is shown only once; they must change it when they first sign in at ${location.origin}/admin.`,
      value: made.temporaryPassword,
      label: 'Temporary password',
    });
  }

  async function resetPassword(a) {
    let r = null;
    const ok = await confirmDialog({
      title: `Reset ${a.email}’s password?`,
      message: 'They are signed out everywhere and get a temporary password, which they must change when they next sign in. Their two-step sign-in stays as it is.',
      confirmLabel: 'Reset password',
      onConfirm: async () => {
        r = await post(`/admins/${a.id}/reset-password`);
      },
    });
    if (!ok) return;
    admins.refresh();
    await showOnce({ title: 'Password reset', message: `Give ${a.email} this temporary password. It is shown only once.`, value: r.temporaryPassword, label: 'Temporary password' });
  }

  async function resetTwoFactor(a) {
    const ok = await confirmDialog({
      title: `Reset ${a.email}’s two-step sign-in?`,
      message: 'For a lost or replaced phone. Their authenticator and recovery codes stop working and they are signed out. They sign in with their password, then set it up again.',
      confirmLabel: 'Reset two-step sign-in',
      danger: true,
      onConfirm: () => post(`/admins/${a.id}/reset-2fa`),
    });
    if (ok) {
      toast('Two-step sign-in reset');
      admins.refresh();
    }
  }

  async function unlock(a) {
    if (await attempt(() => post(`/admins/${a.id}/unlock`), 'Sign-in unlocked')) admins.refresh();
  }

  async function setDisabled(a, disabled) {
    const ok = await confirmDialog({
      title: disabled ? `Disable ${a.email}?` : `Enable ${a.email}?`,
      message: disabled ? 'They are signed out at once and can’t sign in until an admin enables them again.' : 'They can sign in again with their current password.',
      confirmLabel: disabled ? 'Disable' : 'Enable',
      danger: disabled,
      onConfirm: () => patch(`/admins/${a.id}`, { disabled }),
    });
    if (ok) {
      toast(disabled ? 'Admin disabled' : 'Admin enabled');
      admins.refresh();
    }
  }

  async function remove(a) {
    const ok = await formDialog({
      title: `Remove ${a.email}?`,
      description: 'Their admin account is deleted. Past entries in the audit log keep their email. To only block them for now, disable them instead.',
      fields: [{ name: 'confirmEmail', label: `Type ${a.email} to confirm`, required: true, autocomplete: 'off' }],
      submitLabel: 'Remove admin',
      danger: true,
      onSubmit: (v) => del(`/admins/${a.id}`, v),
    });
    if (ok) {
      toast('Admin removed');
      admins.refresh();
    }
  }

  // ───────── Panel rules ─────────
  const rulesRegion = asyncRegion({
    skeleton: 'form',
    label: 'Loading security rules…',
    load: async () => (rules = await get('/security')),
    view: rulesForm,
  });

  function rulesForm(s) {
    const require2fa = h('input', { id: 'sec-require', type: 'checkbox', role: 'switch', checked: s.requireTwoFactor });
    const list = h('textarea', { id: 'sec-ips', class: 'input mono', rows: 5, spellcheck: 'false', placeholder: '203.0.113.7\n198.51.100.0/24' }, s.ipAllowlist.join('\n'));
    const entries = () => list.value.split(/[\s,]+/).map((x) => x.trim()).filter(Boolean);
    const count = h('span', { class: 'counter' });
    const paintCount = () => {
      const n = entries().length;
      count.textContent = n ? plural(n, 'entry', 'entries') : 'Empty: any network';
    };
    list.addEventListener('input', paintCount);
    paintCount();
    const addMine = btn('Add my address', {
      size: 'sm',
      variant: 'ghost',
      icon: 'plus',
      disabled: !s.yourIp,
      onclick: () => {
        if (!entries().includes(s.yourIp)) list.value = [...entries(), s.yourIp].join('\n');
        paintCount();
        list.focus();
      },
    });
    const error = h('p', { class: 'form-error', role: 'alert', hidden: true });
    const save = h('button', { class: 'btn btn-primary', type: 'submit' }, icon('check', 18), h('span', null, 'Save rules'));
    const meOff = !me?.enabled;
    const form = h(
      'form',
      {
        class: 'settings-form stack',
        onsubmit: async (e) => {
          e.preventDefault();
          error.hidden = true;
          save.disabled = true;
          try {
            rules = await put('/security', { ipAllowlist: entries(), requireTwoFactor: require2fa.checked });
            toast('Security rules saved');
            rulesRegion.refresh();
            mine.refresh();
          } catch (err) {
            error.textContent = err.message;
            error.hidden = false;
          } finally {
            save.disabled = false;
          }
        },
      },
      h(
        'label',
        { class: 'check switch-row', for: 'sec-require' },
        require2fa,
        h('span', null, h('strong', null, 'Require two-step sign-in for every admin'), h('small', null, 'Admins without it must set it up before they can use the panel. Turn it on for your own account first.')),
      ),
      meOff && !s.requireTwoFactor ? h('p', { class: 'hint' }, 'Your own two-step sign-in is off, so saving with this switched on is refused.') : null,
      h(
        'div',
        { class: 'field' },
        h('div', { class: 'field-label' }, h('label', { for: 'sec-ips' }, 'IP allowlist'), addMine),
        list,
        h('p', { class: 'hint hint-split' }, h('span', null, 'One address or range per line (CIDR, e.g. 198.51.100.0/24). Leave empty to allow any network. Saving a list without your own address is refused.'), count),
      ),
      h(
        'dl',
        { class: 'kv kv-tight' },
        h('div', { class: 'kv-row' }, h('dt', null, 'Your address now'), h('dd', null, s.yourIp ? h('code', { class: 'audit-ip' }, s.yourIp) : '—')),
        s.envAllowlist.length
          ? h('div', { class: 'kv-row' }, h('dt', null, 'Server allowlist'), h('dd', null, h('span', { class: 'badge-row' }, s.envAllowlist.map((x) => h('code', { class: 'audit-ip' }, x))), h('span', { class: 'cell-sub' }, 'Set by ADMIN_IP_ALLOWLIST on the server. Both lists must allow an address.')))
          : null,
        s.updatedAt ? h('div', { class: 'kv-row' }, h('dt', null, 'Last changed'), h('dd', null, `${fmtDateTime(s.updatedAt)}${s.updatedBy ? ` by ${s.updatedBy}` : ''}`)) : null,
      ),
      h('p', { class: 'callout callout-info' }, icon('info', 18), h('span', null, 'Locked out? Someone with server access can run ', h('code', { class: 'mono' }, 'npm run admin:security -- --clear-allowlist'), ' in the backend folder.')),
      error,
      h('div', { class: 'btn-row' }, save),
    );
    return form;
  }

  function refreshAll() {
    mine.refresh();
    admins.refresh();
    rulesRegion.refresh();
  }

  mine.refresh().then(() => rulesRegion.refresh());
  admins.refresh();

  const el = h(
    'div',
    null,
    pageHeader({ title: 'Admins & security', subtitle: 'Who can use this panel, and how they sign in.', actions: btn('Add admin', { variant: 'primary', icon: 'userPlus', onclick: addAdmin }) }),
    h(
      'div',
      { class: 'stack-lg' },
      h(
        'div',
        { class: 'grid-2 grid-top' },
        card({ title: 'Your two-step sign-in', subtitle: 'A 6-digit code from your phone at every sign-in', actions: h('span', { class: 'card-glyph', 'aria-hidden': 'true' }, icon('phone', 20)) }, mine),
        card({ title: 'Panel rules', subtitle: 'Apply to every admin', actions: h('span', { class: 'card-glyph', 'aria-hidden': 'true' }, icon('lock', 20)) }, rulesRegion),
      ),
      card({ title: 'Admins', subtitle: 'Nobody can disable or remove their own account', className: 'card-flush' }, admins),
    ),
  );
  el.destroy = () => {
    mine.dispose();
    admins.dispose();
    rulesRegion.dispose();
  };
  return el;
}
