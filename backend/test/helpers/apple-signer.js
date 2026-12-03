// Signs App Store style JWS payloads with the TEST-ONLY chain in test/fixtures/apple.
import { readFileSync } from 'node:fs';
import { randomUUID } from 'node:crypto';
import jwt from 'jsonwebtoken';

const dir = new URL('../fixtures/apple/', import.meta.url);
const read = (f) => readFileSync(new URL(f, dir), 'utf8');
const der = (pem) => pem.replace(/-----[^-]+-----|\s/g, '');

const trusted = {
  key: read('leaf.key'),
  x5c: [der(read('leaf.pem')), der(read('inter.pem')), der(read('root.pem'))],
};
// Same shape, but the chain ends at a root the server does not trust.
const untrusted = { key: read('evil.key'), x5c: [der(read('leaf.pem')), der(read('inter.pem')), der(read('evil-root.pem'))] };

export const BUNDLE_ID = 'com.studybuddy.studybuddy';
export const PRO = 'com.studybuddy.studybuddy.pro.monthly';
export const MAX = 'com.studybuddy.studybuddy.max.monthly';
export const PRO_YEARLY = 'com.studybuddy.studybuddy.pro.yearly';
export const MAX_YEARLY = 'com.studybuddy.studybuddy.max.yearly';
export const DAY = 24 * 60 * 60 * 1000;

export function sign(payload, signer = trusted) {
  return jwt.sign(payload, signer.key, { algorithm: 'ES256', header: { alg: 'ES256', x5c: signer.x5c } });
}
export const signUntrusted = (payload) => sign(payload, untrusted);

let txCounter = 1_000_000;

/** A signed transaction. Pass `signedDate` explicitly to control ordering. */
export function transaction(o = {}) {
  const now = o.now ?? Date.now();
  return {
    transactionId: String(o.transactionId ?? ++txCounter),
    originalTransactionId: String(o.originalTransactionId ?? '900000000001'),
    bundleId: o.bundleId ?? BUNDLE_ID,
    productId: o.productId ?? PRO,
    purchaseDate: o.purchaseDate ?? now,
    originalPurchaseDate: o.originalPurchaseDate ?? now,
    expiresDate: o.expiresDate ?? now + 30 * DAY,
    type: 'Auto-Renewable Subscription',
    appAccountToken: o.appAccountToken,
    environment: o.environment ?? 'Sandbox',
    signedDate: o.signedDate ?? now,
    revocationDate: o.revocationDate,
  };
}

export function renewalInfo(o = {}) {
  return {
    originalTransactionId: String(o.originalTransactionId ?? '900000000001'),
    productId: o.productId ?? PRO,
    autoRenewProductId: o.autoRenewProductId ?? o.productId ?? PRO,
    autoRenewStatus: o.autoRenewStatus ?? 1,
    isInBillingRetryPeriod: o.isInBillingRetryPeriod,
    gracePeriodExpiresDate: o.gracePeriodExpiresDate,
    environment: o.environment ?? 'Sandbox',
    signedDate: o.signedDate ?? Date.now(),
  };
}

/** A V2 server notification wrapping a transaction (and optionally renewal info). */
export function notification({ type, subtype, txn, renewal, signedDate, uuid, bundleId }) {
  return sign({
    notificationType: type,
    subtype,
    notificationUUID: uuid ?? randomUUID(),
    version: '2.0',
    signedDate: signedDate ?? Date.now(),
    data: {
      environment: 'Sandbox',
      bundleId: bundleId ?? BUNDLE_ID,
      bundleVersion: '1',
      status: 1,
      signedTransactionInfo: txn ? sign(txn) : undefined,
      signedRenewalInfo: renewal ? sign(renewal) : undefined,
    },
  });
}
