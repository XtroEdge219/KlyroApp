export const dynamic = 'force-dynamic';

// Where Stripe sends people when the app has no page of its own (a native app, or a web app that
// did not say where to come back to).
export function GET(req) {
  const ok = new URL(req.url).searchParams.get('checkout') === 'success';
  const title = ok ? 'Payment received' : 'Checkout cancelled';
  const body = ok
    ? 'Thank you! Go back to the StudyBuddy app — your plan unlocks as soon as it opens.'
    : 'No charge was made. You can close this page and choose a plan again in the StudyBuddy app.';
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title} · StudyBuddy</title><style>body{font:16px/1.5 system-ui,sans-serif;margin:0;min-height:100vh;display:grid;place-items:center;background:#f0fdf4;color:#111827}main{max-width:420px;padding:32px;text-align:center}h1{font-size:24px;margin:0 0 8px}p{color:#4b5563;margin:0}</style></head><body><main><h1>${title}</h1><p>${body}</p></main></body></html>`;
  return new Response(html, { headers: { 'Content-Type': 'text/html; charset=utf-8' } });
}
