import { post, setToken } from '../api.js';
import { h, icon, svg } from '../dom.js';

/** Sign-in screen. Calls [onSignedIn(admin)] on success. */
export default function loginPage({ onSignedIn, notice }) {
  const error = h('p', { class: 'form-error', role: 'alert', hidden: true });
  const email = h('input', { id: 'login-email', class: 'input', type: 'email', name: 'email', autocomplete: 'username', required: true, autofocus: true, spellcheck: 'false' });
  const password = h('input', { id: 'login-password', class: 'input', type: 'password', name: 'password', autocomplete: 'current-password', required: true });
  const reveal = h('button', { class: 'input-affix-btn', type: 'button', 'aria-label': 'Show password', 'aria-pressed': 'false', title: 'Show or hide the password you are typing' }, icon('eyeOff', 16));
  reveal.addEventListener('click', () => {
    const show = password.type === 'password';
    password.type = show ? 'text' : 'password';
    reveal.setAttribute('aria-pressed', String(show));
    reveal.setAttribute('aria-label', show ? 'Hide password' : 'Show password');
    reveal.replaceChildren(icon(show ? 'eye' : 'eyeOff', 16));
  });
  const submit = h('button', { class: 'btn btn-primary btn-block', type: 'submit' }, h('span', null, 'Sign in'), icon('arrowRight', 16));

  const isDark = () => document.documentElement.getAttribute('data-theme') === 'dark';
  const themeBtn = h('button', { class: 'btn btn-ghost btn-icon login-theme', type: 'button' });
  const paintTheme = () => {
    themeBtn.replaceChildren(icon(isDark() ? 'sun' : 'moon', 18));
    themeBtn.setAttribute('aria-label', isDark() ? 'Switch to light theme' : 'Switch to dark theme');
    themeBtn.title = themeBtn.getAttribute('aria-label');
  };
  themeBtn.addEventListener('click', () => {
    const dark = !isDark();
    document.documentElement.setAttribute('data-theme', dark ? 'dark' : 'light');
    try {
      localStorage.setItem('sb_admin_theme', dark ? 'dark' : 'light');
    } catch {
      /* storage blocked */
    }
    paintTheme();
  });
  paintTheme();

  const point = (iconName, label, text) => h('li', null, h('span', { class: 'login-point-icon' }, icon(iconName, 18)), h('span', { class: 'login-point-body' }, h('span', { class: 'login-point-label' }, label), h('span', { class: 'login-point-text' }, text)));

  // Decorative contour lines: concentric ellipses, drawn once and faded out by CSS.
  const contours = svg(
    'svg',
    { class: 'login-contours', viewBox: '0 0 600 800', preserveAspectRatio: 'xMaxYMax slice', 'aria-hidden': 'true', focusable: 'false' },
    ...Array.from({ length: 14 }, (_, i) => svg('ellipse', { cx: 560, cy: 720, rx: 70 + i * 44, ry: 56 + i * 38, transform: `rotate(${-18 + i * 1.5} 560 720)` })),
  );

  const form = h(
    'form',
    {
      class: 'stack',
      onsubmit: async (e) => {
        e.preventDefault();
        error.hidden = true;
        submit.disabled = true;
        submit.prepend(h('span', { class: 'spinner spinner-sm', 'aria-hidden': 'true' }));
        try {
          const r = await post('/auth/login', { email: email.value, password: password.value });
          setToken(r.token);
          onSignedIn(r.admin);
        } catch (err) {
          error.textContent = err.message;
          error.hidden = false;
          password.value = '';
          password.focus();
        } finally {
          submit.disabled = false;
          submit.querySelector('.spinner')?.remove();
        }
      },
    },
    notice ? h('p', { class: 'callout callout-info', role: 'status' }, icon('info', 18), h('span', null, notice)) : null,
    h('div', { class: 'field' }, h('label', { for: 'login-email' }, 'Email'), h('div', { class: 'input-lead' }, icon('mail', 16), email)),
    h('div', { class: 'field' }, h('label', { for: 'login-password' }, 'Password'), h('div', { class: 'input-lead input-affix' }, icon('lock', 16), password, reveal)),
    error,
    submit,
  );

  return h(
    'main',
    { class: 'login' },
    h(
      'aside',
      { class: 'login-aside' },
      contours,
      h('div', { class: 'brand brand-lg' }, h('img', { class: 'brand-mark', src: '/admin/logo.png', alt: '', width: '32', height: '32' }), h('span', null, 'StudyBuddy'), h('span', { class: 'brand-tag' }, 'Admin')),
      h(
        'div',
        { class: 'login-pitch' },
        h('h2', null, 'Run StudyBuddy from one place.'),
        h('p', null, 'Look after accounts, plans, AI usage and announcements. Every change you make is recorded in the audit log.'),
        h(
          'ul',
          { class: 'login-points' },
          point('users', 'Accounts', 'Manage students, teachers and admins'),
          point('card', 'Plans', 'Set limits and prices, oversee subscriptions'),
          point('sparkles', 'AI usage', 'Track requests, tokens and the model in use'),
          point('log', 'Audit log', 'Every change is recorded'),
        ),
      ),
      h('p', { class: 'login-foot' }, icon('lock', 14), 'Admin access only'),
    ),
    h(
      'section',
      { class: 'login-main' },
      themeBtn,
      h(
        'div',
        { class: 'login-card' },
        h('div', { class: 'brand login-brand-sm' }, h('img', { class: 'brand-mark', src: '/admin/logo.png', alt: '', width: '32', height: '32' }), h('span', null, 'StudyBuddy Admin')),
        h('span', { class: 'login-badge' }, icon('shield', 22)),
        h('div', { class: 'login-head' }, h('h1', null, 'Welcome back'), h('p', { class: 'page-sub' }, 'Sign in with your admin account. Accounts are created by the server owner.')),
        form,
        h('p', { class: 'login-note' }, icon('log', 14), 'Every change you make is recorded in the audit log.'),
      ),
    ),
  );
}
