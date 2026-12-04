// Verification of App Store signed data (transactions, renewal info, server notifications).
// Nothing the client says about a purchase is trusted until it chains to an Apple root.
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  Environment,
  SignedDataVerifier,
  VerificationException,
  VerificationStatus,
} from '@apple/app-store-server-library';
import { config } from './config.js';
import { HttpError } from './http.js';

let verifiers;

function loadRoots(dir) {
  const files = readdirSync(dir).filter((f) => /\.(cer|der|pem|crt)$/i.test(f));
  if (!files.length) throw new Error(`No Apple root certificates found in ${dir}`);
  return files.map((f) => readFileSync(join(dir, f)));
}

function buildVerifiers() {
  const roots = loadRoots(config.apple.rootCertDir);
  const { bundleId, appAppleId, onlineChecks } = config.apple;
  const out = [];
  for (const name of config.apple.environments) {
    if (config.isProd && name !== 'Production' && name !== 'Sandbox') {
      throw new Error(`APPLE_ENVIRONMENTS may only contain Production and Sandbox in production (got ${name}).`);
    }
    const environment = Object.values(Environment).find((e) => e === name);
    if (!environment) throw new Error(`Unknown Apple environment "${name}".`);
    if (environment === Environment.PRODUCTION && appAppleId === undefined) {
      console.warn('[apple] Production environment skipped: set APPLE_APP_ID to accept real purchases.');
      continue;
    }
    out.push(new SignedDataVerifier(roots, onlineChecks, environment, bundleId, appAppleId));
  }
  if (!out.length) throw new Error('No usable Apple environment configured.');
  return out;
}

const all = () => (verifiers ??= buildVerifiers());

/** Test hook: re-read config (root certs / environments) on next use. */
export function resetAppleVerifiers() {
  verifiers = undefined;
}

/** Runs `fn(verifier)` against each configured environment; returns the first success. */
async function tryEach(fn) {
  let retryable = false;
  for (const v of all()) {
    try {
      return await fn(v);
    } catch (e) {
      if (!(e instanceof VerificationException)) throw e;
      if (e.status === VerificationStatus.RETRYABLE_VERIFICATION_FAILURE) retryable = true;
    }
  }
  if (retryable) {
    throw new HttpError(503, 'Could not reach Apple to verify the purchase. Try again shortly.', 'verification_unavailable');
  }
  throw new HttpError(400, 'That purchase could not be verified.', 'invalid_receipt');
}

export const verifyTransaction = (jws) => {
  if (typeof jws !== 'string' || jws.length < 20 || jws.length > 20_000) {
    throw new HttpError(400, 'Missing purchase data.', 'invalid_receipt');
  }
  return tryEach((v) => v.verifyAndDecodeTransaction(jws));
};

export const verifyNotification = (jws) => {
  if (typeof jws !== 'string' || jws.length < 20 || jws.length > 100_000) {
    throw new HttpError(400, 'Missing payload.', 'invalid_receipt');
  }
  return tryEach((v) => v.verifyAndDecodeNotification(jws));
};

export const verifyRenewalInfo = (jws) => tryEach((v) => v.verifyAndDecodeRenewalInfo(jws));
