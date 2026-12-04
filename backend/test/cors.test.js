// CORS lives in src/proxy.js (Next runs it ahead of every /api request). The in-process test bridge skips
// the proxy, so it is exercised directly here.
import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { createApp } from './helpers/app.mjs';
import { proxy } from '../src/proxy.js';

const req = (method, origin) => new Request('http://localhost/api/me', { method, headers: origin ? { origin } : {} });

describe('cors', () => {
  test('preflight from a web origin is answered with 204 and the allow headers', () => {
    const res = proxy(req('OPTIONS', 'https://app.example.com'));
    assert.equal(res.status, 204);
    assert.equal(res.headers.get('access-control-allow-origin'), 'https://app.example.com');
    assert.match(res.headers.get('access-control-allow-methods'), /PATCH/);
    assert.match(res.headers.get('access-control-allow-headers'), /Authorization/);
    assert.equal(res.headers.get('access-control-allow-credentials'), null);
  });

  test('actual requests get the allow-origin header, native clients (no Origin) do not', () => {
    const web = proxy(req('GET', 'https://app.example.com'));
    assert.equal(web.headers.get('access-control-allow-origin'), 'https://app.example.com');
    assert.equal(web.headers.get('vary'), 'Origin');
    const native = proxy(req('GET'));
    assert.equal(native.headers.get('access-control-allow-origin'), null);
  });
});

describe('routing', () => {
  test('unknown API paths answer a JSON 404', async () => {
    const server = createApp().listen(0);
    await new Promise((r) => server.once('listening', r));
    try {
      const res = await fetch(`http://127.0.0.1:${server.address().port}/api/nope`);
      assert.equal(res.status, 404);
      assert.equal((await res.json()).error.code, 'not_found');
    } finally {
      await new Promise((r) => server.close(r));
    }
  });
});
