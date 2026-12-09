// XtroEdge AI speaks the Messages format: callProvider translates to it and back (no database).
import assert from 'node:assert/strict';
import { afterEach, test } from 'node:test';
import { outputBudget } from '../src/lib/ai.js';
import { callProvider, isMessagesApi, readUsage } from '../src/lib/aiProvider.js';

const realFetch = globalThis.fetch;
afterEach(() => {
  globalThis.fetch = realFetch;
});

const cfg = { baseUrl: 'https://api-code.xtroedge.com/api/v1/', apiKey: 'xek_test_key_123', timeoutMs: 5000 };
const PNG = 'data:image/png;base64,iVBORw0KGgo=';

test('only XtroEdge hosts use the Messages route', () => {
  assert.equal(isMessagesApi('https://api-code.xtroedge.com/api/v1'), true);
  assert.equal(isMessagesApi('https://api.openai.com/v1'), false);
  assert.equal(isMessagesApi('not a url'), false);
});

test('chat-completions request → Messages request → chat-completions reply', async () => {
  let seen;
  globalThis.fetch = async (url, init) => {
    seen = { url, headers: init.headers, body: JSON.parse(init.body) };
    return new Response(
      JSON.stringify({
        id: 'msg_1',
        model: 'pro',
        content: [{ type: 'text', text: '{"ok":' }, { type: 'text', text: 'true}' }],
        stop_reason: 'end_turn',
        usage: { input_tokens: 12, output_tokens: 4 },
      }),
      { status: 200 },
    );
  };
  const out = await callProvider(cfg, {
    model: 'pro',
    messages: [
      { role: 'system', content: 'Reply in JSON.' },
      { role: 'user', content: 'First' },
      { role: 'user', content: [{ type: 'text', text: 'Read this' }, { type: 'image_url', image_url: { url: PNG } }] },
    ],
    temperature: 0.2,
    max_tokens: 256,
    response_format: { type: 'json_object' },
  });

  assert.equal(seen.url, 'https://api-code.xtroedge.com/api/v1/messages');
  assert.equal(seen.headers['x-api-key'], 'xek_test_key_123');
  assert.equal(seen.headers.authorization, undefined);
  assert.deepEqual(seen.body, {
    model: 'pro',
    max_tokens: 256,
    system: 'Reply in JSON.',
    messages: [
      {
        role: 'user',
        content: [
          { type: 'text', text: 'First' },
          { type: 'text', text: 'Read this' },
          { type: 'image', source: { type: 'base64', media_type: 'image/png', data: 'iVBORw0KGgo=' } },
        ],
      },
    ],
  });

  assert.equal(out.status, 200);
  const reply = JSON.parse(out.text);
  assert.equal(reply.choices[0].message.content, '{"ok":true}');
  assert.equal(reply.choices[0].finish_reason, 'stop');
  assert.deepEqual(readUsage(out.text), { promptTokens: 12, completionTokens: 4 });
});

test('a cut-off reply reports finish_reason length; errors pass through untouched', async () => {
  globalThis.fetch = async () =>
    new Response(JSON.stringify({ content: [{ type: 'text', text: 'Half' }], stop_reason: 'max_tokens' }), { status: 200 });
  const cut = await callProvider(cfg, { messages: [{ role: 'user', content: 'Hi' }] });
  assert.equal(JSON.parse(cut.text).choices[0].finish_reason, 'length');

  globalThis.fetch = async () => new Response('{"detail":"Not authenticated"}', { status: 401 });
  const denied = await callProvider(cfg, { messages: [{ role: 'user', content: 'Hi' }] });
  assert.equal(denied.status, 401);
  assert.equal(denied.text, '{"detail":"Not authenticated"}');
});

test('other providers still get chat-completions with a bearer key', async () => {
  let seen;
  globalThis.fetch = async (url, init) => {
    seen = { url, headers: init.headers };
    return new Response('{"choices":[]}', { status: 200 });
  };
  const out = await callProvider({ ...cfg, baseUrl: 'https://api.openai.com/v1' }, { messages: [{ role: 'user', content: 'Hi' }] });
  assert.equal(seen.url, 'https://api.openai.com/v1/chat/completions');
  assert.equal(seen.headers.authorization, 'Bearer xek_test_key_123');
  assert.equal(out.text, '{"choices":[]}');
});

test('cached prompt tokens count as input the call used', async () => {
  globalThis.fetch = async () =>
    new Response(
      JSON.stringify({
        content: [{ type: 'text', text: 'Hi' }],
        stop_reason: 'end_turn',
        usage: { input_tokens: 4, cache_creation_input_tokens: 900, cache_read_input_tokens: 2100, output_tokens: 30 },
      }),
      { status: 200 },
    );
  const out = await callProvider(cfg, { messages: [{ role: 'user', content: 'Hi' }] });
  assert.deepEqual(readUsage(out.text), { promptTokens: 3004, completionTokens: 30 });
  assert.equal(JSON.parse(out.text).usage.prompt_tokens_details.cached_tokens, 2100);
});

test('each call asks only for the answer length its task needs, never above the admin cap', () => {
  assert.equal(outputBudget(undefined, 4096), 4096);
  assert.equal(outputBudget('nope', 4096), 4096);
  assert.equal(outputBudget(0, 4096), 4096);
  assert.equal(outputBudget(180, 4096), 180);
  assert.equal(outputBudget(10, 4096), 64);
  assert.equal(outputBudget(9000, 4096), 4096);
  assert.equal(outputBudget(700, 512), 512);
});
