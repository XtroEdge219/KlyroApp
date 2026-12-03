import { OAuth2Client } from 'google-auth-library';
import { config } from './config.js';
import { badRequest, HttpError, unauthorized } from './http.js';

const client = new OAuth2Client();

/** Checks signature (Google's published keys), issuer, expiry and audience. */
let verifyToken = async (idToken) => {
  const ticket = await client.verifyIdToken({ idToken, audience: config.google.clientIds });
  return ticket.getPayload();
};

/** Tests replace the verifier so no real Google token is needed. */
export function setGoogleVerifier(fn) {
  verifyToken = fn;
}

/**
 * Verifies a Google ID token from the app and returns the identity it vouches
 * for: `{ sub, email, name }`. The email is always one Google has verified.
 */
export async function verifyGoogleIdToken(idToken) {
  if (config.google.clientIds.length === 0) {
    throw new HttpError(503, 'Google sign-in isn’t set up on this server yet.', 'google_not_configured');
  }
  if (typeof idToken !== 'string' || idToken.length < 20 || idToken.length > 4096) {
    throw badRequest('Missing Google credential.', 'invalid_field');
  }
  let payload;
  try {
    payload = await verifyToken(idToken);
  } catch {
    throw unauthorized('Google couldn’t confirm your sign-in. Try again.', 'google_invalid_token');
  }
  if (!payload?.sub || typeof payload.email !== 'string') {
    throw unauthorized('Google didn’t share an email address for this account.', 'google_invalid_token');
  }
  if (payload.email_verified !== true && payload.email_verified !== 'true') {
    throw unauthorized('That Google account’s email address isn’t verified.', 'google_unverified');
  }
  return {
    sub: String(payload.sub),
    email: payload.email.trim().toLowerCase(),
    name: typeof payload.name === 'string' ? payload.name.trim() : '',
  };
}
