import { authenticateAdmin } from './admin/auth.js';
import { runAfterResponse } from './background.js';
import { config } from './config.js';
import { HttpError } from './http.js';
import { maybeRunMaintenance } from './maintenance.js';
import { ensurePlans } from './plans.js';
import { enforceLimit } from './ratelimit.js';
import { assertRole, authenticate } from './security.js';

/**
 * Wraps one HTTP method of a Route Handler: authentication, role check, rate limits, body parsing,
 * plan-catalogue freshness and error → JSON mapping live here, once, so a route file is only its
 * own logic:
 *
 *   export const POST = route({ auth: 'user', roles: ['teacher'] }, async ({ userId, body }) => {
 *     return { ok: true };              // plain value → 200 JSON
 *     return json({ id }, 201);         // explicit status
 *     return new Response(...);         // full control (CSV, HTML, images)
 *   });
 *
 * Options:
 *   auth    'user' (app access token) | 'admin' (admin-panel token) | false (public)
 *   roles   ['student'] / ['teacher']: 403 for other account types (auth: 'user' only)
 *   body    'json' (default; an object, `{}` when none was sent) | 'raw' (Buffer in ctx.raw) | 'none'
 *   maxBody largest body accepted in bytes (default 5 MB)
 *   limits  [{ key: (ctx) => string, limit, windowSeconds, message }] — checked before the body is read
 *
 * The handler receives { req, params, query, body, raw, ip, userAgent } plus, by auth mode,
 * { userId, sessionId, user } or { admin }.
 */
export function route(options, handler) {
  const { auth = 'user', roles, body: bodyMode = 'json', maxBody = 5 * 1024 * 1024, limits = [] } = options ?? {};

  return async function handle(req, routeContext) {
    try {
      await ensurePlans();
      const url = new URL(req.url);
      const ctx = {
        req,
        params: (await routeContext?.params) ?? {},
        query: Object.fromEntries(url.searchParams),
        ip: clientIp(req),
        userAgent: req.headers.get('user-agent') ?? '',
        body: {},
        raw: null,
      };

      if (auth === 'user') {
        Object.assign(ctx, await authenticate(req));
        if (roles) assertRole(ctx.user, roles);
      } else if (auth === 'admin') {
        if (!config.admin.enabled) throw new HttpError(404, 'Route not found.', 'not_found');
        ctx.admin = await authenticateAdmin(req, ctx.ip);
      }

      for (const spec of limits) {
        const key = spec.key(ctx);
        if (key) await enforceLimit({ ...spec, key });
      }

      if (bodyMode !== 'none' && !['GET', 'HEAD'].includes(req.method)) {
        if (bodyMode === 'raw') ctx.raw = await readRaw(req, maxBody);
        else ctx.body = await readJson(req, maxBody);
      }

      const out = await handler(ctx);
      // Signed-in traffic doubles as the clock for scheduled announcements and data retention.
      if (auth) {
        const pending = maybeRunMaintenance();
        if (pending) runAfterResponse(pending);
      }
      return out instanceof Response ? out : json(out ?? { ok: true });
    } catch (err) {
      return errorResponse(err, req);
    }
  };
}

/** JSON response. API responses carry personal data, so they are never cached. */
export function json(data, status = 200, headers = {}) {
  return Response.json(data, { status, headers: { 'Cache-Control': 'no-store', ...headers } });
}

/** `{ error: { message, code } }`, the shape the apps and the admin panel read. */
export function errorResponse(err, req) {
  if (err instanceof HttpError) {
    return json({ error: { message: err.message, code: err.code } }, err.status);
  }
  // The user behind a still-valid access token was deleted.
  if (err?.code === '23503') {
    return json({ error: { message: 'Your account no longer exists.', code: 'unauthorized' } }, 401);
  }
  console.error('[error]', req?.method, req?.url, err);
  return json({ error: { message: 'Something went wrong on our side.', code: 'server_error' } }, 500);
}

/** Error JSON for a handler that needs to answer with extra fields next to `error`. */
export const failure = (status, message, code, extra = {}) => json({ error: { message, code }, ...extra }, status);

/** Best guess of the caller's address: the platform's proxy sets these headers, clients can't. */
export function clientIp(req) {
  const h = req.headers;
  const forwarded = h.get('x-vercel-forwarded-for') || h.get('x-forwarded-for') || '';
  return (h.get('x-real-ip') || forwarded.split(',')[0] || '127.0.0.1').trim();
}

async function readRaw(req, maxBody) {
  const declared = Number(req.headers.get('content-length'));
  if (declared > maxBody) throw tooLarge();
  const buf = Buffer.from(await req.arrayBuffer());
  if (buf.length > maxBody) throw tooLarge();
  return buf;
}

async function readJson(req, maxBody) {
  const type = req.headers.get('content-type') ?? '';
  if (!type.toLowerCase().includes('json')) return {};
  const declared = Number(req.headers.get('content-length'));
  if (declared > maxBody) throw tooLarge();
  const text = await req.text();
  if (text.length > maxBody) throw tooLarge();
  if (!text.trim()) return {};
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch {
    throw new HttpError(400, 'Invalid JSON body.', 'bad_json');
  }
  if (parsed === null || typeof parsed !== 'object') throw new HttpError(400, 'Invalid JSON body.', 'bad_json');
  return parsed;
}

const tooLarge = () => new HttpError(413, 'Request is too large.', 'too_large');
