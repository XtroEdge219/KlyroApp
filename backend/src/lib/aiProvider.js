// One place that talks to the AI provider (any OpenAI-compatible chat-completions endpoint),
// used by the app's /api/ai/chat proxy and by the admin panel's "Test connection".

/**
 * POSTs [body] to `<baseUrl>/chat/completions`. Never throws: a network failure or timeout comes
 * back as `status: 0` with `failure: 'timeout' | 'network'`.
 * @param {{baseUrl: string, apiKey: string, timeoutMs: number}} cfg
 */
export async function callProvider(cfg, body, timeoutMs = cfg.timeoutMs) {
  const base = cfg.baseUrl.replace(/\/+$/, '');
  const started = Date.now();
  try {
    const res = await fetch(`${base}/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${cfg.apiKey}` },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(timeoutMs),
    });
    const text = await res.text();
    return { status: res.status, text, latencyMs: Date.now() - started };
  } catch (e) {
    const timedOut = e?.name === 'TimeoutError' || e?.name === 'AbortError';
    return { status: 0, text: '', latencyMs: Date.now() - started, failure: timedOut ? 'timeout' : 'network' };
  }
}

/** Token counts the provider reported, or nulls when it didn't. */
export function readUsage(text) {
  try {
    const u = JSON.parse(text)?.usage;
    const n = (v) => (Number.isFinite(v) && v >= 0 ? Math.round(v) : null);
    return { promptTokens: n(u?.prompt_tokens), completionTokens: n(u?.completion_tokens) };
  } catch {
    return { promptTokens: null, completionTokens: null };
  }
}

/** The provider's own error message, with the API key scrubbed out, for the admin only. */
export function providerMessage(text, apiKey = '') {
  let msg = '';
  try {
    const j = JSON.parse(text);
    const e = Array.isArray(j) ? j[0]?.error : j?.error;
    msg = typeof e === 'string' ? e : (e?.message ?? j?.message ?? '');
  } catch {
    msg = String(text ?? '');
  }
  msg = String(msg).replace(/\s+/g, ' ').trim();
  if (apiKey.length >= 8) msg = msg.split(apiKey).join('***');
  return msg.slice(0, 240);
}

/** Plain-language reason a provider call failed. */
export function explainFailure(result, apiKey = '') {
  if (result.failure === 'timeout') return 'The provider did not answer in time.';
  if (result.failure === 'network') return 'Could not reach the provider. Check the base URL and the server’s internet connection.';
  const detail = providerMessage(result.text, apiKey);
  const why =
    result.status === 401 || result.status === 403
      ? 'The provider rejected the API key.'
      : result.status === 404
        ? 'The provider doesn’t know that model or URL.'
        : result.status === 429
          ? 'The provider says this key is out of quota or going too fast.'
          : result.status === 400
            ? 'The provider refused the request. Check the API key and the model name.'
            : `The provider answered ${result.status}.`;
  return detail ? `${why} (${detail})` : why;
}
