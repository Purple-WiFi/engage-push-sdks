import test from 'node:test';
import assert from 'node:assert/strict';
import { EngagePushClient, MemoryStorage } from './index';

test('registers device, logs in, reports events, and tracks tap', async () => {
  const calls: Array<{ url: string; method: string; headers: Record<string, string> }> = [];
  const fakeFetch: typeof fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    const method = init?.method ?? 'GET';
    const headers = (init?.headers ?? {}) as Record<string, string>;
    calls.push({ url, method, headers });
    const payload = url.endsWith('/devices')
      ? { data: { uuid: 'dev-rn-1', device_secret: 'sec-rn-1', trust: 'anonymous' } }
      : { data: { accepted: true } };
    return new Response(JSON.stringify(payload), { status: 200, headers: { 'Content-Type': 'application/json' } });
  }) as typeof fetch;

  const client = new EngagePushClient();
  client.initialize('site-rn', { baseUrl: 'https://engage.test', storage: new MemoryStorage(), fetchImpl: fakeFetch });

  const uuid = await client.registerDevice({ platform: 'ios', token: 'a'.repeat(64), notificationsEnabled: true });
  assert.equal(uuid, 'dev-rn-1');
  await client.login('ann@example.org', { ts: 1700000000, sig: 'deadbeef' });
  assert.equal(calls.at(-1)?.headers['X-Engage-Device-Secret'], 'sec-rn-1');
  assert.equal(calls.at(-1)?.headers['X-Engage-Kit'], 'react-native/1.0.0');

  let openedTarget: string | undefined;
  client.onNotificationOpened((p) => {
    openedTarget = p.targetUrl;
  });
  await client.handleNotificationOpened({ recipient_uuid: 'rec-1', url: 'https://engage.test/l/rn', target_url: 'https://shop.test' });
  assert.equal(openedTarget, 'https://shop.test');
  assert.equal(calls.at(-1)?.url, 'https://engage.test/l/rn');
});
