import { after } from 'next/server.js';

/**
 * Keeps [promise] alive until the response has been sent. On serverless hosts an instance may be
 * frozen right after responding, so bookkeeping that is not awaited must be registered here.
 * Outside a Next.js request (scripts, tests) the promise simply runs on its own.
 */
export function runAfterResponse(promise) {
  try {
    after(() => promise);
  } catch {
    // not inside a request scope: the promise is already running
  }
  return promise;
}
