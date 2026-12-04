import { NextResponse } from 'next/server';

// CORS for the API (the web build of the app calls it from another origin). Native apps don't send an
// Origin header and ignore this. CORS_ORIGINS="*" (default) allows every origin; a comma-separated list
// restricts it. Credentials are never used (auth is a bearer token), so "*" is safe.
const ORIGINS = (process.env.CORS_ORIGINS || '*')
  .split(',')
  .map((s) => s.trim())
  .filter(Boolean);

function allowedOrigin(origin) {
  if (!origin) return null;
  if (ORIGINS.includes('*')) return origin;
  return ORIGINS.includes(origin) ? origin : null;
}

export function proxy(request) {
  const origin = allowedOrigin(request.headers.get('origin'));
  const headers = origin
    ? {
        'Access-Control-Allow-Origin': origin,
        'Access-Control-Allow-Methods': 'GET,POST,PUT,PATCH,DELETE,OPTIONS',
        'Access-Control-Allow-Headers': 'Content-Type, Authorization',
        'Access-Control-Max-Age': '600',
        Vary: 'Origin',
      }
    : { Vary: 'Origin' };

  if (request.method === 'OPTIONS') return new NextResponse(null, { status: 204, headers });

  const response = NextResponse.next();
  for (const [k, v] of Object.entries(headers)) response.headers.set(k, v);
  return response;
}

export const config = { matcher: '/api/:path*' };
