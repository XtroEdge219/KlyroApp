// Serves the App Router route handlers from src/app over a real HTTP socket, in the test process,
// so tests exercise exactly what `next start` would (same handlers, same wrapper) without a build,
// and can still reach module state (settings cache, activity throttle) directly.
import { readdirSync } from 'node:fs';
import { createServer } from 'node:http';
import { dirname, join, relative, sep } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const appDir = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'src', 'app');

function* routeFiles(dir) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = join(dir, entry.name);
    if (entry.isDirectory()) yield* routeFiles(full);
    else if (entry.name === 'route.js') yield full;
  }
}

function compile(file) {
  const segments = relative(appDir, dirname(file)).split(sep).filter((s) => s && !/^\(.*\)$/.test(s));
  return { file, segments };
}

const routes = [...routeFiles(appDir)].map(compile).sort((a, b) => score(b) - score(a));

// Static segments win over dynamic ones, like Next's router.
function score(r) {
  return r.segments.reduce((s, seg, i) => s + (seg.startsWith('[') ? 1 : 3) * 10 ** (8 - i), 0);
}

function match(route, parts) {
  const params = {};
  for (let i = 0; i < route.segments.length; i++) {
    const seg = route.segments[i];
    if (seg.startsWith('[...')) {
      params[seg.slice(4, -1)] = parts.slice(i).map(decodeURIComponent);
      return params;
    }
    if (parts[i] === undefined) return null;
    if (seg.startsWith('[')) params[seg.slice(1, -1)] = decodeURIComponent(parts[i]);
    else if (seg !== parts[i]) return null;
  }
  return parts.length === route.segments.length ? params : null;
}

const modules = new Map();
const load = (file) => {
  if (!modules.has(file)) modules.set(file, import(pathToFileURL(file).href));
  return modules.get(file);
};

export async function dispatch(req) {
  const url = new URL(req.url);
  const parts = url.pathname.split('/').filter(Boolean);
  for (const route of routes) {
    const params = match(route, parts);
    if (!params) continue;
    const mod = await load(route.file);
    const handler = mod[req.method] ?? (req.method === 'HEAD' ? mod.GET : undefined);
    if (!handler) return new Response(null, { status: 405 });
    return handler(req, { params: Promise.resolve(params) });
  }
  return Response.json({ error: { message: 'Route not found.', code: 'not_found' } }, { status: 404 });
}

export function createApp() {
  const server = createServer(async (nodeReq, nodeRes) => {
    try {
      const chunks = [];
      for await (const c of nodeReq) chunks.push(c);
      const body = chunks.length ? Buffer.concat(chunks) : undefined;
      const headers = new Headers();
      for (const [k, v] of Object.entries(nodeReq.headers)) if (v !== undefined) headers.set(k, Array.isArray(v) ? v.join(', ') : v);
      const req = new Request(`http://${nodeReq.headers.host}${nodeReq.url}`, {
        method: nodeReq.method,
        headers,
        body: ['GET', 'HEAD'].includes(nodeReq.method) ? undefined : body,
      });
      const res = await dispatch(req);
      nodeRes.writeHead(res.status, Object.fromEntries(res.headers));
      nodeRes.end(Buffer.from(await res.arrayBuffer()));
    } catch (err) {
      console.error('[test app]', err);
      nodeRes.writeHead(500).end();
    }
  });
  return server;
}
