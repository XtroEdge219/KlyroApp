// One place that talks to the AI provider (any OpenAI-compatible chat-completions endpoint),
// used by the app's /api/ai/chat proxy and by the admin panel's "Test connection".

// XtroEdge AI (api-code.xtroedge.com) has no chat-completions route; it speaks the Messages format
// at `<baseUrl>/messages`. Requests are translated there and the reply is turned back into a
// chat-completions body, so callers (and the app) never see the difference.
export const isMessagesApi = (baseUrl) => {
  try {
    return new URL(baseUrl).hostname.endsWith('xtroedge.com');
  } catch {
    return false;
  }
};

/** A chat-completions request body → a Messages request body. */
export function toMessagesRequest(body) {
  const system = [];
  const messages = [];
  for (const m of body.messages ?? []) {
    if (m.role === 'system') {
      system.push(typeof m.content === 'string' ? m.content : m.content.map((p) => p.text ?? '').join('\n'));
      continue;
    }
    const blocks = (typeof m.content === 'string' ? [{ type: 'text', text: m.content }] : m.content).map((p) => {
      if (p.type !== 'image_url') return { type: 'text', text: p.text ?? '' };
      const [, mediaType, data] = /^data:(image\/[\w.+-]+);base64,(.*)$/s.exec(p.image_url.url) ?? [];
      return { type: 'image', source: { type: 'base64', media_type: mediaType === 'image/jpg' ? 'image/jpeg' : mediaType, data } };
    });
    // The Messages format wants user/assistant turns to alternate: merge neighbours with the same role.
    const last = messages.at(-1);
    if (last?.role === m.role) last.content.push(...blocks);
    else messages.push({ role: m.role, content: blocks });
  }
  if (messages[0]?.role !== 'user') messages.unshift({ role: 'user', content: [{ type: 'text', text: '(start)' }] });
  // No `temperature`: XtroEdge's current models answer 400 "temperature is deprecated".
  return {
    ...(body.model ? { model: body.model } : {}),
    max_tokens: body.max_tokens ?? 4096,
    ...(system.length ? { system: system.join('\n\n') } : {}),
    messages,
  };
}

/** A Messages response body → a chat-completions response body (JSON text). */
export function fromMessagesResponse(text) {
  let j;
  try {
    j = JSON.parse(text);
  } catch {
    return text;
  }
  const content = (j?.content ?? []).filter((b) => b?.type === 'text').map((b) => b.text).join('');
  // `input_tokens` is only the uncached part; cached prompt text is reported apart and is still
  // input the call used (without it a long quiz prompt logged as "4 tokens").
  const u = j?.usage;
  const count = (v) => (Number.isFinite(v) && v >= 0 ? v : 0);
  const prompt = u?.input_tokens == null ? null : count(u.input_tokens) + count(u.cache_creation_input_tokens) + count(u.cache_read_input_tokens);
  return JSON.stringify({
    id: j?.id ?? '',
    object: 'chat.completion',
    model: j?.model ?? '',
    choices: [{ index: 0, message: { role: 'assistant', content }, finish_reason: j?.stop_reason === 'max_tokens' ? 'length' : 'stop' }],
    usage: {
      prompt_tokens: prompt,
      completion_tokens: u?.output_tokens ?? null,
      prompt_tokens_details: { cached_tokens: count(u?.cache_read_input_tokens) },
    },
  });
}

/**
 * POSTs [body] to `<baseUrl>/chat/completions` (or the Messages route for XtroEdge AI, see above).
 * Never throws: a network failure or timeout comes back as `status: 0` with
 * `failure: 'timeout' | 'network'`.
 * @param {{baseUrl: string, apiKey: string, timeoutMs: number}} cfg
 */
export async function callProvider(cfg, body, timeoutMs = cfg.timeoutMs) {
  const base = cfg.baseUrl.replace(/\/+$/, '');
  const messagesApi = isMessagesApi(base);
  const started = Date.now();
  try {
    const res = await fetch(messagesApi ? `${base}/messages` : `${base}/chat/completions`, {
      method: 'POST',
      headers: messagesApi
        ? { 'content-type': 'application/json', 'x-api-key': cfg.apiKey }
        : { 'content-type': 'application/json', authorization: `Bearer ${cfg.apiKey}` },
      body: JSON.stringify(messagesApi ? toMessagesRequest(body) : body),
      signal: AbortSignal.timeout(timeoutMs),
    });
    let text = await res.text();
    if (messagesApi && res.ok) text = fromMessagesResponse(text);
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
    const detail = typeof j?.detail === 'string' ? j.detail : '';
    msg = typeof e === 'string' ? e : (e?.message ?? j?.message ?? detail);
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
