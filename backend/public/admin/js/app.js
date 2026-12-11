import { get, hasToken, onSessionExpired, post, setToken } from './api.js';
import { avatar, btn, errorBlock, formDialog, toast } from './components.js';
import { clear, h, icon } from './dom.js';
import { closePopovers } from './dropdown.js';
import aiPage from './pages/ai.js';
import announcementsPage from './pages/announcements.js';
import appErrorsPage from './pages/appErrors.js';
import auditPage from './pages/audit.js';
import classesPage from './pages/classes.js';
import dashboardPage from './pages/dashboard.js';
import feedbackPage from './pages/feedback.js';
import libraryPage from './pages/library.js';
import loginPage from './pages/login.js';
import maintenancePage from './pages/maintenance.js';
import planDetailPage from './pages/planDetail.js';
import plansPage from './pages/plans.js';
import questionsPage from './pages/questions.js';
import revenuePage from './pages/revenue.js';
import securityPage from './pages/security.js';
import settingsPage from './pages/settings.js';
import setupPage from './pages/setup.js';
import studentsPage from './pages/students.js';
import subscriptionsPage from './pages/subscriptions.js';
import teachersPage from './pages/teachers.js';
import usagePage from './pages/usage.js';
import userDetailPage from './pages/userDetail.js';
import { ensurePlans } from './plansStore.js';
import { parseHash } from './router.js';

const app = document.getElementById('app');

// Grouped in the sidebar; `group` entries are headings.
const NAV = [
  { path: '/dashboard', label: 'Overview', icon: 'dashboard' },
  { group: 'People' },
  { path: '/students', label: 'Students', icon: 'cap' },
  { path: '/teachers', label: 'Teachers', icon: 'briefcase' },
  { path: '/classes', label: 'Classes', icon: 'school' },
  { group: 'Content' },
  { path: '/questions', label: 'Questions', icon: 'listChecks' },
  { path: '/library', label: 'Library', icon: 'book' },
  { group: 'Business' },
  { path: '/subscriptions', label: 'Subscriptions', icon: 'card' },
  { path: '/revenue', label: 'Revenue', icon: 'dollar' },
  { path: '/plans', label: 'Plans', icon: 'layers' },
  { group: 'Usage & AI' },
  { path: '/usage', label: 'Usage', icon: 'activity' },
  { path: '/ai', label: 'AI usage', icon: 'sparkles' },
  { path: '/settings', label: 'AI settings', icon: 'settings' },
  { group: 'Support' },
  { path: '/announcements', label: 'Announcements', icon: 'megaphone' },
  { path: '/feedback', label: 'Feedback', icon: 'messages' },
  { path: '/errors', label: 'App errors', icon: 'bug' },
  { group: 'System' },
  { path: '/admins', label: 'Admins & security', icon: 'shield' },
  { path: '/maintenance', label: 'Maintenance', icon: 'archive' },
  { path: '/audit', label: 'Audit log', icon: 'log' },
];

const ROUTES = [
  { pattern: /^\/dashboard$/, page: dashboardPage, nav: '/dashboard', title: 'Overview' },
  { pattern: /^\/users\/([0-9a-f-]{36})$/i, page: userDetailPage, nav: null, title: 'User', param: 'id' },
  { pattern: /^\/students$/, page: studentsPage, nav: '/students', title: 'Students' },
  { pattern: /^\/teachers$/, page: teachersPage, nav: '/teachers', title: 'Teachers' },
  { pattern: /^\/subscriptions$/, page: subscriptionsPage, nav: '/subscriptions', title: 'Subscriptions' },
  { pattern: /^\/revenue$/, page: revenuePage, nav: '/revenue', title: 'Revenue' },
  { pattern: /^\/plans$/, page: plansPage, nav: '/plans', title: 'Plans' },
  { pattern: /^\/plans\/([a-z][a-z0-9]{1,19})$/, page: planDetailPage, nav: '/plans', title: 'Plan', param: 'id' },
  { pattern: /^\/usage$/, page: usagePage, nav: '/usage', title: 'Usage' },
  { pattern: /^\/ai$/, page: aiPage, nav: '/ai', title: 'AI usage' },
  { pattern: /^\/settings$/, page: settingsPage, nav: '/settings', title: 'AI settings' },
  { pattern: /^\/announcements$/, page: announcementsPage, nav: '/announcements', title: 'Announcements' },
  { pattern: /^\/feedback$/, page: feedbackPage, nav: '/feedback', title: 'Feedback' },
  { pattern: /^\/errors$/, page: appErrorsPage, nav: '/errors', title: 'App errors' },
  { pattern: /^\/classes$/, page: classesPage, nav: '/classes', title: 'Classes' },
  { pattern: /^\/questions$/, page: questionsPage, nav: '/questions', title: 'Questions' },
  { pattern: /^\/library$/, page: libraryPage, nav: '/library', title: 'Library' },
  { pattern: /^\/admins$/, page: securityPage, nav: '/admins', title: 'Admins & security' },
  { pattern: /^\/maintenance$/, page: maintenancePage, nav: '/maintenance', title: 'Maintenance' },
  { pattern: /^\/audit$/, page: auditPage, nav: '/audit', title: 'Audit log' },
];

let admin = null;
let shell = null; // { main, nav links }
let current = null; // mounted page element (with optional destroy)

// ───────── Theme ─────────
const isDark = () => document.documentElement.getAttribute('data-theme') === 'dark';
function setTheme(dark) {
  document.documentElement.setAttribute('data-theme', dark ? 'dark' : 'light');
  try {
    localStorage.setItem('sb_admin_theme', dark ? 'dark' : 'light');
  } catch {
    /* ignore */
  }
}

function themeButton() {
  const b = h('button', { class: 'btn btn-ghost btn-icon', type: 'button' });
  const paint = () => {
    b.replaceChildren(icon(isDark() ? 'sun' : 'moon', 18));
    b.setAttribute('aria-label', isDark() ? 'Switch to light theme' : 'Switch to dark theme');
    b.title = b.getAttribute('aria-label');
  };
  b.addEventListener('click', () => {
    // Colours are CSS variables (charts too, via `style.fill = 'var(--…)'`), so the page repaints
    // by itself. Never re-route here: that threw away the loaded data and showed skeletons again.
    setTheme(!isDark());
    paint();
  });
  paint();
  return b;
}

// ───────── Screens ─────────
function showLogin(notice) {
  closePopovers(); // a menu from the page being left must not float over the next one
  current?.destroy?.();
  current = null;
  shell = null;
  clear(app);
  app.append(loginPage({ notice, onSignedIn: (a, session) => enter(a, { needsTwoFactor: session?.setupTwoFactor }) }));
  document.title = 'Sign in · StudyBuddy Admin';
}

/** Opens the panel, or first the setup an admin must finish (new password, two-step sign-in). */
async function enter(a, { needsTwoFactor } = {}) {
  admin = a;
  if (needsTwoFactor === undefined && !admin.twoFactor) {
    try {
      needsTwoFactor = (await get('/auth/2fa')).required;
    } catch {
      needsTwoFactor = false; // the shell's first request will ask again if it matters
    }
  }
  const steps = [admin.mustChangePassword && 'password', needsTwoFactor && !admin.twoFactor && 'twoFactor'].filter(Boolean);
  if (steps.length) showSetup(steps);
  else showShell();
}

function showSetup(steps) {
  closePopovers();
  current?.destroy?.();
  current = null;
  shell = null;
  clear(app);
  app.append(setupPage({ admin, steps, onDone: (a) => { admin = { ...a, twoFactor: a.twoFactor || steps.includes('twoFactor') }; showShell(); }, onSignOut: signOut }));
  document.title = 'Finish setting up · StudyBuddy Admin';
}

function changePassword() {
  formDialog({
    title: 'Change password',
    description: 'You’ll stay signed in here. Other browsers are signed out.',
    fields: [
      { name: 'currentPassword', label: 'Current password', type: 'password', required: true, autocomplete: 'current-password' },
      { name: 'newPassword', label: 'New password', type: 'password', required: true, autocomplete: 'new-password', hint: 'At least 8 characters.' },
    ],
    submitLabel: 'Change password',
    onSubmit: async (v) => {
      const r = await post('/auth/password', v);
      setToken(r.token);
    },
  }).then((ok) => ok && toast('Password changed'));
}

async function signOut() {
  try {
    await post('/auth/logout');
  } catch {
    /* the token may already be dead */
  }
  setToken(null);
  admin = null;
  showLogin();
}

function showShell() {
  clear(app);
  const links = new Map();
  const nav = h(
    'nav',
    { class: 'nav', 'aria-label': 'Main' },
    NAV.map((n) => {
      if (n.group) return h('p', { class: 'nav-group' }, n.group);
      const a = h('a', { class: 'nav-link', href: `#${n.path}` }, icon(n.icon, 18), h('span', null, n.label));
      links.set(n.path, a);
      return a;
    }),
  );
  const closeDrawer = () => document.body.classList.remove('drawer-open');
  const sidebar = h(
    'aside',
    { class: 'sidebar', id: 'sidebar' },
    h('div', { class: 'brand' }, h('img', { class: 'brand-mark', src: '/admin/logo.png', alt: '', width: '32', height: '32' }), h('span', null, 'StudyBuddy'), h('span', { class: 'brand-tag' }, 'Admin')),
    nav,
    h(
      'div',
      { class: 'sidebar-foot' },
      h('div', { class: 'me' }, avatar(admin.name, admin.email, 32), h('div', { class: 'me-text' }, h('strong', null, admin.name || admin.email.split('@')[0]), h('span', null, admin.email))),
      h('div', { class: 'sidebar-actions' }, btn('Password', { variant: 'ghost', size: 'sm', icon: 'key', onclick: changePassword }), btn('Sign out', { variant: 'ghost', size: 'sm', icon: 'logout', onclick: signOut }), themeButton()),
    ),
  );
  const menu = h('button', { class: 'btn btn-ghost btn-icon menu-btn', type: 'button', 'aria-label': 'Open menu', 'aria-controls': 'sidebar', onclick: () => document.body.classList.toggle('drawer-open') }, icon('menu', 20));
  const topbar = h('header', { class: 'topbar' }, menu, h('div', { class: 'brand' }, h('img', { class: 'brand-mark', src: '/admin/logo.png', alt: '', width: '32', height: '32' }), h('span', null, 'StudyBuddy Admin')));
  const main = h('main', { class: 'content', id: 'main', tabindex: '-1' });
  const scrim = h('div', { class: 'scrim', onclick: closeDrawer });
  nav.addEventListener('click', (e) => e.target.closest('a') && closeDrawer());
  app.append(h('div', { class: 'shell' }, sidebar, h('div', { class: 'workspace' }, topbar, main), scrim));
  shell = { main, links };
  route();
}

// ───────── Routing ─────────
let routeSeq = 0;
async function route() {
  if (!hasToken() || !admin) return;
  if (!shell) return;
  const { path, query } = parseHash();
  const match = ROUTES.map((r) => ({ r, m: path.match(r.pattern) })).find((x) => x.m);
  closePopovers(); // a menu from the page being left must not float over the next one
  current?.destroy?.();
  current = null;
  clear(shell.main);
  if (!match) {
    location.replace('#/dashboard');
    return;
  }
  for (const [p, a] of shell.links) {
    if (p === match.r.nav) a.setAttribute('aria-current', 'page');
    else a.removeAttribute('aria-current');
  }
  document.title = `${match.r.title} · StudyBuddy Admin`;
  const seq = ++routeSeq;
  try {
    await ensurePlans(); // plan names and filter options come from the catalogue
    const el = await match.r.page({ query, params: match.r.param ? { [match.r.param]: match.m[1].toLowerCase() } : {} });
    if (seq !== routeSeq) {
      el.destroy?.();
      return;
    }
    current = el;
    shell.main.append(el);
    window.scrollTo(0, 0);
    shell.main.focus({ preventScroll: true });
  } catch (e) {
    // Rules can change while signed in (another admin requires two-step sign-in, or resets this password).
    if (e.code === 'two_factor_required') return showSetup(['twoFactor']);
    if (e.code === 'password_change_required') return showSetup(['password']);
    shell.main.append(errorBlock(e, () => route()));
  }
}

window.addEventListener('hashchange', () => route());

onSessionExpired(() => {
  admin = null;
  showLogin('Your session ended. Sign in again to continue.');
});

// ───────── Start ─────────
async function start() {
  if (!hasToken()) return showLogin();
  // The boot screen from index.html stays up until the shell replaces it.
  try {
    await enter((await get('/auth/me')).admin);
  } catch {
    // An expired token already routed to the login screen via onSessionExpired.
    if (!admin) {
      setToken(null);
      showLogin();
    }
  }
}

start();
