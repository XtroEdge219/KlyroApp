import { config } from '@/lib/config.js';

export const dynamic = 'force-dynamic';

const link = (href, label) => `<li><a href="${href}">${label}</a></li>`;

export function GET() {
  const html =
    `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>StudyBuddy API</title>` +
    `<style>body{font:16px/1.5 system-ui,sans-serif;max-width:32rem;margin:15vh auto;padding:0 1.5rem;color:#0d1f17}h1{font-size:1.5rem;margin:0 0 .25rem}a{color:#0f7a43}p{color:#4b5c53}</style>` +
    `<h1>StudyBuddy API</h1><p>The server is running.</p><ul>${config.webAppUrl ? link(config.webAppUrl, 'Open the web app') : ''}${config.admin.enabled ? link('/admin', 'Admin panel') : ''}${link('/health', 'Health check')}${link('/terms', 'Terms')}${link('/privacy', 'Privacy')}</ul></html>`;
  return new Response(html, { headers: { 'Content-Type': 'text/html; charset=utf-8' } });
}
