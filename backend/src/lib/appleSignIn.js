import crypto from 'node:crypto';
import jwt from 'jsonwebtoken';
import { config } from './config.js';
import { badRequest, unauthorized } from './http.js';

// "Sign in with Apple": the app sends the identity token Apple signed for it. We check the
// signature against Apple's published keys, the issuer, the audience (our bundle id) and
// expiry, plus the nonce the app generated so a captured token can't be replayed.

const ISSUER = 'https://appleid.apple.com';
const KEYS_URL = `${ISSUER}/auth/keys`;
const KEYS_TTL_MS = 60 * 60 * 1000;

let cache = { at: 0, keys: new Map() };

async function keyFor(kid, fresh = false) {
  if (fresh || Date.now() - cache.at > KEYS_TTL_MS || cache.keys.size === 0) {
    const res = await fetch(KEYS_URL, { signal: AbortSignal.timeout(8000) });
    if (!res.ok) throw new Error(`Apple keys answered ${res.status}`);
    const { keys } = await res.json();
    cache = {
      at: Date.now(),
      keys: new Map(keys.map((k) => [k.kid, crypto.createPublicKey({ key: k, format: 'jwk' })])),
    };
  }
  return cache.keys.get(kid) ?? null;
}

let verifyToken = async (identityToken) => {
  const kid = jwt.decode(identityToken, { complete: true })?.header?.kid;
  let key = kid ? await keyFor(kid) : null;
  key ??= kid ? await keyFor(kid, true) : null; // Apple rotated its keys
  if (!key) throw new Error('unknown signing key');
  return jwt.verify(identityToken, key, {
    algorithms: ['RS256'],
    issuer: ISSUER,
    audience: config.apple.signInAudiences,
  });
};

/** Tests replace the verifier so no real Apple token is needed. */
export function setAppleVerifier(fn) {
  verifyToken = fn;
}

export const nonceHash = (raw) => crypto.createHash('sha256').update(String(raw)).digest('hex');

/**
 * Verifies an Apple identity token and returns `{ sub, email, name }`. The email may be
 * Apple's private relay address, or missing when the account is already known by `sub`.
 */
export async function verifyAppleIdentityToken({ identityToken, nonce, name }) {
  if (typeof identityToken !== 'string' || identityToken.length < 20 || identityToken.length > 8192) {
    throw badRequest('Missing Apple credential.', 'invalid_field');
  }
  let payload;
  try {
    payload = await verifyToken(identityToken);
  } catch {
    throw unauthorized('Apple couldn’t confirm your sign-in. Try again.', 'apple_invalid_token');
  }
  if (!payload?.sub) throw unauthorized('Apple couldn’t confirm your sign-in. Try again.', 'apple_invalid_token');
  // The app hashes a random nonce into the request; Apple echoes the hash in the token.
  if (payload.nonce !== undefined || nonce !== undefined) {
    if (typeof nonce !== 'string' || payload.nonce !== nonceHash(nonce)) {
      throw unauthorized('Apple couldn’t confirm your sign-in. Try again.', 'apple_invalid_token');
    }
  } else if (config.isProd) {
    throw unauthorized('Apple couldn’t confirm your sign-in. Try again.', 'apple_invalid_token');
  }
  const email = typeof payload.email === 'string' ? payload.email.trim().toLowerCase() : '';
  if (email && payload.email_verified !== true && payload.email_verified !== 'true') {
    throw unauthorized('That Apple account’s email address isn’t verified.', 'apple_unverified');
  }
  return {
    sub: String(payload.sub),
    email,
    name: typeof name === 'string' ? name.trim().slice(0, 120) : '',
  };
}
