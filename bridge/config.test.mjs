import { test } from 'node:test';
import assert from 'node:assert/strict';
import { isTailnetAddress, parseArgs } from './config.mjs';

test('accepts only Tailscale addresses', () => {
  for (const a of ['100.64.0.1', '100.127.255.254', '::ffff:100.100.1.2', 'fd7a:115c:a1e0::1']) {
    assert.equal(isTailnetAddress(a), true, a);
  }
  for (const a of ['100.63.255.255', '100.128.0.1', '127.0.0.1', '192.168.1.10', '::1', 'fd7a:115c:a1e1::1', '', null]) {
    assert.equal(isTailnetAddress(a), false, String(a));
  }
});

test('parses --flag value, --flag=value and bare flags', () => {
  assert.deepEqual(parseArgs(['stray', '--host', '1.2.3.4', '--port=7801', '--allow-non-tailnet']), {
    host: '1.2.3.4',
    port: '7801',
    'allow-non-tailnet': 'true',
  });
});
