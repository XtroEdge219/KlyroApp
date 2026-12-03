import { get, hasToken, onSessionExpired, post, setToken } from './api.js';
import { avatar, btn, errorBlock, formDialog, loadingBlock, toast } from './components.js';
import { clear, h, icon } from './dom.js';
import aiPage from './pages/ai.js';
import announcementsPage from './pages/announcements.js';
import auditPage from './pages/audit.js';
import dashboardPage from './pages/dashboard.js';
import loginPage from './pages/login.js';
import planDetailPage from './pages/planDetail.js';
import plansPage from './pages/plans.js';
import settingsPage from './pages/settings.js';
import studentsPage from './pages/students.js';
import subscriptionsPage from './pages/subscriptions.js';
import teachersPage from './pages/teachers.js';
import usagePage from './pages/usage.js';
import userDetailPage from './pages/userDetail.js';
import usersPage from './pages/users.js';
import { ensurePlans } from './plansStore.js';
import { parseHash } from './router.js';

const app = document.getElementById('app');

const NAV = [
  { path: '/dashboard', label: 'Overview', icon: 'dashboard' },
  { path: '/users', label: 'Users', icon: 'users' },
  { path: '/students', label: 'Students', icon: 'cap' },
  { path: '/teachers', label: 'Teachers', icon: 'briefcase' },
  { path: '/subscriptions', label: 'Subscriptions', icon: 'card' },
  { path: '/plans', label: 'Plans', icon: 'layers' },
  { path: '/usage', label: 'Usage', icon: 'activity' },
  { path: '/ai', label: 'AI usage', icon: 'sparkles' },
  { path: '/settings', label: 'AI settings', icon: 'settings' },
  { path: '/announcements', label: 'Announcements', icon: 'megaphone' },
  { path: '/audit', label: 'Audit log', icon: 'log' },
];

const ROUTES = [
  { pattern: /^\/dashboard$/, page: dashboardPage, nav: '/dashboard', title: 'Overview' },
  { pattern: /^\/users$/, page: usersPage, nav: '/users', title: 'Users' },
  { pattern: /^\/users\/([0-9a-f-]{36})$/i, page: userDetailPage, nav: '/users', title: 'User', param: 'id' },
  { pattern: /^\/students$/, page: studentsPage, nav: '/students', title: 'Students' },
  { pattern: /^\/teachers$/, page: teachersPage, nav: '/teachers', title: 'Teachers' },
  { pattern: /^\/subscriptions$/, page: subscriptionsPage, nav: '/subscriptions', title: 'Subscriptions' },
  { pattern: /^\/plans$/, page: plansPage, nav: '/plans', title: 'Plans' },
  { pattern: /^\/plans\/([a-z][a-z0-9]{1,19})$/, page: planDetailPage, nav: '/plans', title: 'Plan', param: 'id' },
  { pattern: /^\/usage$/, page: usagePage, nav: '/usage', title: 'Usage' },
  { pattern: /^\/ai$/, page: aiPage, nav: '/ai', title: 'AI usage' },
  { pattern: /^\/settings$/, page: settingsPage, nav: '/settings', title: 'AI settings' },
  { pattern: /^\/announcements$/, page: announcementsPage, nav: '/announcements', title: 'Announcements' },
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
    setTheme(!isDark());
    paint();
    route(true); // redraw charts with the new theme colours
  });
  paint();
  return b;
}

// ───────── Screens ─────────
function showLogin(notice) {
  current?.destroy?.();
  current = null;
  shell = null;
  clear(app);
  app.append(loginPage({ notice, onSignedIn: (a) => { admin = a; showShell(); } }));
  document.title = 'Sign in · StudyBuddy Admin';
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
      const a = h('a', { class: 'nav-link', href: `#${n.path}` }, icon(n.icon, 18), h('span', null, n.label));
      links.set(n.path, a);
      return a;
    }),
  );
  const closeDrawer = () => document.body.classList.remove('drawer-open');
  const sidebar = h(
    'aside',
    { class: 'sidebar', id: 'sidebar' },
    h('div', { class: 'brand' }, h('span', { class: 'brand-mark' }, icon('cap', 20)), h('span', null, 'StudyBuddy'), h('span', { class: 'brand-tag' }, 'Admin')),
    nav,
    h(
      'div',
      { class: 'sidebar-foot' },
      h('div', { class: 'me' }, avatar(admin.name, admin.email, 32), h('div', { class: 'me-text' }, h('strong', null, admin.name || admin.email.split('@')[0]), h('span', null, admin.email))),
      h('div', { class: 'sidebar-actions' }, btn('Password', { variant: 'ghost', size: 'sm', icon: 'key', onclick: changePassword }), btn('Sign out', { variant: 'ghost', size: 'sm', icon: 'logout', onclick: signOut }), themeButton()),
    ),
  );
  const menu = h('button', { class: 'btn btn-ghost btn-icon menu-btn', type: 'button', 'aria-label': 'Open menu', 'aria-controls': 'sidebar', onclick: () => document.body.classList.toggle('drawer-open') }, icon('menu', 20));
  const topbar = h('header', { class: 'topbar' }, menu, h('div', { class: 'brand' }, h('span', { class: 'brand-mark' }, icon('cap', 18)), h('span', null, 'StudyBuddy Admin')));
  const main = h('main', { class: 'content', id: 'main', tabindex: '-1' });
  const scrim = h('div', { class: 'scrim', onclick: closeDrawer });
  nav.addEventListener('click', (e) => e.target.closest('a') && closeDrawer());
  app.append(h('div', { class: 'shell' }, sidebar, h('div', { class: 'workspace' }, topbar, main), scrim));
  shell = { main, links };
  route();
}

// ───────── Routing ─────────
let routeSeq = 0;
async function route(force = false) {
  if (!hasToken() || !admin) return;
  if (!shell) return;
  const { path, query } = parseHash();
  const match = ROUTES.map((r) => ({ r, m: path.match(r.pattern) })).find((x) => x.m);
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
    if (!force) {
      window.scrollTo(0, 0);
      shell.main.focus({ preventScroll: true });
    }
  } catch (e) {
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
  app.append(loadingBlock('Loading…'));
  try {
    admin = (await get('/auth/me')).admin;
    showShell();
  } catch {
    // An expired token already routed to the login screen via onSessionExpired.
    if (!admin) {
      setToken(null);
      showLogin();
    }
  }
}

start();
