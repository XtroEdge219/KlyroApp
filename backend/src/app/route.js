import { config } from '@/lib/config.js';

export const dynamic = 'force-dynamic';

const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

const ICON = {
  book: '<path d="M2 4h6a4 4 0 0 1 4 4v13a3 3 0 0 0-3-3H2z"/><path d="M22 4h-6a4 4 0 0 0-4 4v13a3 3 0 0 1 3-3h7z"/>',
  arrow: '<path d="M5 12h14M13 6l6 6-6 6"/>',
  shield: '<path d="M12 3l8 3v6c0 4.5-3.2 8-8 9-4.8-1-8-4.5-8-9V6z"/><path d="m9 12 2 2 4-4"/>',
};
const svg = (name, size = 16) =>
  `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICON[name]}</svg>`;

// The home page of the deployment: a live look at the student app and the admin panel.
export function GET() {
  const app = config.webAppUrl ? `${config.webAppUrl.replace(/\/+$/, '')}/app/` : '';
  const admin = config.admin.enabled;

  const appPanel = app
    ? `<figure class="panel panel-app">
        <div class="phone"><iframe src="${esc(app)}" title="Live preview of the StudyBuddy app" loading="lazy"></iframe></div>
        <figcaption>
          <h2>Student &amp; teacher app</h2>
          <p>Quizzes from your own notes, flashcards, maths, mock tests and class exams. This is the running app, so tap around.</p>
          <a class="btn btn-primary" href="${esc(app)}">Open the web app ${svg('arrow')}</a>
        </figcaption>
      </figure>`
    : '';

  const adminPanel = admin
    ? `<figure class="panel panel-admin">
        <div class="browser" aria-label="Admin panel preview">
          <div class="browser-bar"><i></i><i></i><i></i><span>/admin</span></div>
          <div class="browser-view" data-scale-frame>
            <iframe src="/admin" title="Live preview of the admin panel" loading="lazy" tabindex="-1"></iframe>
          </div>
        </div>
        <figcaption>
          <h2>Admin panel</h2>
          <p>Students, teachers, plans, AI usage and announcements in one place. Sign-in is required; every change is written to an audit log.</p>
          <a class="btn btn-ghost" href="/admin">${svg('shield')} Open the admin panel</a>
        </figcaption>
      </figure>`
    : '';

  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>StudyBuddy</title>
<meta name="description" content="StudyBuddy: the app, the admin panel and the API behind them.">
<meta name="theme-color" content="#16A34A">
<link rel="icon" href="/logo.png" type="image/png">
<link rel="stylesheet" href="/home.css">
</head>
<body>
<header class="nav"><div class="wrap nav-in">
  <a class="brand" href="/" aria-label="StudyBuddy home"><img class="logo" src="/logo.png" alt="" width="32" height="32">StudyBuddy</a>
  <span class="status" role="status"><i></i>All systems running</span>
</div></header>
<main class="wrap">
  <section class="intro">
    <p class="eyebrow">StudyBuddy platform</p>
    <h1>The app and the admin panel, live.</h1>
    <p class="lead">Both previews below are the real thing running on this server, not screenshots.</p>
  </section>
  <div class="panels${app && admin ? '' : ' single'}">${appPanel}${adminPanel}</div>
</main>
<footer class="foot"><div class="wrap foot-in">
  <span>© StudyBuddy</span>
  <nav aria-label="Links"><a href="/health">Health</a><a href="/terms">Terms</a><a href="/privacy">Privacy</a></nav>
</div></footer>
<script src="/home.js" defer></script>
</body>
</html>`;
  return new Response(html, { headers: { 'Content-Type': 'text/html; charset=utf-8' } });
}
