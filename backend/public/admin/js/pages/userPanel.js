import { get } from '../api.js';
import { asyncRegion, avatar, badge, btn } from '../components.js';
import { h, icon } from '../dom.js';
import { dropdownOpen } from '../dropdown.js';
import { actionLabel, describeDetails, fmtDate, fmtNum, relTime, ROLE_LABEL } from '../format.js';
import { learningTitle, learningView } from './learning.js';
import { changePlanFor, deleteUser, reinstateUser, sendPasswordReset, suspendUser } from './userActions.js';
import { planBadge } from './users.js';

let current = null; // one panel at a time

/**
 * Side panel with a quick view of one account and its most common actions.
 * `onChanged()` is called after anything that changes the account, so the list can refresh;
 * `onDeleted()` after the account was deleted from the panel (falls back to `onChanged`), `onClose()` once the panel is gone.
 * Returns { close }.
 */
export function openUserPanel({ id, onChanged, onDeleted, onClose }) {
  current?.close();
  const previous = document.activeElement;
  const titleId = 'user-panel-title';

  const region = asyncRegion({
    label: 'Loading account…',
    load: () => get(`/users/${id}`),
    view: (d) => body(d),
  });
  const closeBtn = btn('', { variant: 'ghost', icon: 'x', ariaLabel: 'Close user details', onclick: () => close() });
  const panel = h(
    'aside',
    { class: 'panel', role: 'dialog', 'aria-modal': 'true', 'aria-labelledby': titleId },
    h('header', { class: 'panel-head' }, h('h2', { id: titleId }, 'User Details'), closeBtn),
    h('div', { class: 'panel-body' }, region),
  );
  const scrim = h('div', { class: 'panel-scrim', onclick: () => close() });
  const root = h('div', { class: 'panel-root' }, scrim, panel);

  function onKey(e) {
    if (e.key === 'Escape' && !dropdownOpen()) {
      e.stopPropagation();
      close();
    } else if (e.key === 'Tab') {
      const items = [...panel.querySelectorAll('a[href],button:not([disabled])')];
      if (!items.length) return;
      const first = items[0];
      const last = items[items.length - 1];
      if (e.shiftKey && document.activeElement === first) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault();
        first.focus();
      }
    }
  }
  function close() {
    if (current?.root !== root) return;
    current = null;
    document.removeEventListener('keydown', onKey);
    region.dispose();
    root.classList.add('is-closing');
    document.body.classList.remove('has-panel');
    setTimeout(() => root.remove(), 160);
    if (previous?.isConnected) previous.focus?.();
    onClose?.();
  }
  function reload() {
    region.refresh();
    onChanged?.();
  }
  async function remove(target) {
    if (!(await deleteUser(target))) return;
    close();
    (onDeleted ?? onChanged)?.();
  }

  function body(d) {
    const { user, subscription: sub, ai } = d;
    const target = { id: user.id, email: user.email };
    const name = user.name || user.email.split('@')[0];
    const lastSeen = d.activity.lastSeenAt ?? d.sessions[0]?.lastUsedAt ?? null;
    const pills = [];
    if (user.suspended) pills.push(badge('Suspended', 'danger', 'ban'));
    else if (!user.emailVerified) pills.push(badge('Unverified', 'warn'));
    else pills.push(badge('Active', 'success'));
    pills.push(planBadge(sub.plan));
    if (user.aiBlocked) pills.push(badge('AI blocked', 'warn', 'sparkles'));

    const row = (label, value) => h('div', { class: 'panel-row' }, h('dt', null, label), h('dd', null, value));
    const run = (fn) => fn().then((ok) => ok && reload());
    const paidByApple = sub.source === 'apple' && !sub.adminGranted;
    const recent = d.history.slice(0, 5);
    const tone = (el, t) => (el.classList.add(`btn-tone-${t}`), el);

    return h(
      'div',
      { class: 'panel-content' },
      h(
        'section',
        { class: 'panel-hero' },
        avatar(user.name, user.email, 72),
        h('h3', { class: 'panel-name' }, name),
        h('p', { class: 'panel-email' }, user.email),
        h('div', { class: 'badge-row' }, pills),
      ),
      h(
        'section',
        { class: 'panel-section' },
        h('h3', null, 'Details'),
        h(
          'dl',
          { class: 'panel-list' },
          row('Role', h('span', { class: 'role-chip' }, icon(user.role === 'teacher' ? 'users' : 'cap', 16), ROLE_LABEL[user.role] ?? user.role)),
          row('Joined', h('span', { class: 'cell-date cell-date-end' }, fmtDate(user.createdAt), h('small', null, relTime(user.createdAt)))),
          row('Last active', lastSeen ? relTime(lastSeen) : 'Never'),
          row('AI tokens used', h('span', { title: 'This month' }, fmtNum(ai.tokens))),
        ),
        user.suspended ? h('p', { class: 'callout callout-danger panel-note', role: 'status' }, icon('ban', 16), h('span', null, user.suspendedReason || 'Suspended, no reason recorded.')) : null,
      ),
      d.learning ? h('section', { class: 'panel-section' }, h('h3', null, learningTitle(d.learning)), learningView(d.learning)) : null,
      h(
        'section',
        { class: 'panel-actions' },
        tone(btn('Change Plan', { variant: 'secondary', icon: 'gift', onclick: () => run(() => changePlanFor(target, d)), disabled: paidByApple, title: paidByApple ? 'Paid through the App Store, so Apple controls this plan' : undefined }), 'brand'),
        btn('Reset Password', { variant: 'secondary', icon: 'key', onclick: () => run(() => sendPasswordReset(target)), disabled: !user.emailVerified, title: user.emailVerified ? undefined : 'The email address isn’t verified yet' }),
        user.suspended
          ? tone(btn('Reinstate Account', { variant: 'secondary', icon: 'shield', onclick: () => run(() => reinstateUser(target)) }), 'brand')
          : tone(btn('Suspend Account', { variant: 'secondary', icon: 'ban', onclick: () => run(() => suspendUser(target)) }), 'danger'),
        tone(btn('Delete Account', { variant: 'secondary', icon: 'trash', onclick: () => remove({ ...target, role: user.role }) }), 'danger'),
        h('a', { class: 'panel-link', href: `#/users/${user.id}`, onclick: () => close() }, 'Open full profile', icon('external', 14)),
      ),
      h(
        'section',
        { class: 'panel-section' },
        h('h3', null, 'Recent Audit Log'),
        recent.length
          ? h(
              'ul',
              { class: 'timeline' },
              recent.map((a) => {
                const extra = describeDetails(a.action, a.details);
                return h('li', null, h('span', { class: 'timeline-dot' }), h('div', null, h('p', { class: 'timeline-text' }, h('strong', null, actionLabel(a.action)), extra ? ` · ${extra}` : ''), h('p', { class: 'timeline-meta' }, `${relTime(a.at)} · ${a.admin}`)));
              }),
            )
          : h('p', { class: 'muted' }, 'No admin has changed this account yet.'),
      ),
    );
  }

  current = { close, root };
  document.body.append(root);
  document.body.classList.add('has-panel');
  document.addEventListener('keydown', onKey);
  closeBtn.focus();
  region.refresh();
  return { close };
}

export const closeUserPanel = () => current?.close();
