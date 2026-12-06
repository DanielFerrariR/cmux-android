// End to end: runs the real bridge against a fake cmux socket and checks the
// security boundary over HTTP (token, method allowlist, upload paths).

import { spawn } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';

const TOKEN = 'test-token-0123456789abcdefghij';
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'shannon-bridge-'));
const socketPath = path.join(dir, 'cmux.sock');
const calls = [];
let fake, bridge, base;

/** Answers like cmux: one JSON reply per newline-delimited JSON request. */
function startFakeCmux() {
  const replies = {
    'system.ping': { pong: true },
    'mobile.workspace.list': { workspaces: [{ id: 'WS-1', title: 'scratch', surfaces: [] }] },
    'notification.list': { notifications: [] },
  };
  fake = net.createServer((sock) => {
    let buf = '';
    sock.setEncoding('utf8');
    sock.on('data', (chunk) => {
      buf += chunk;
      let nl;
      while ((nl = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, nl);
        buf = buf.slice(nl + 1);
        // Sidebar statuses come from a text command, answered in lines.
        if (line.startsWith('list_status')) {
          calls.push('list_status');
          sock.write('claude-code=Running icon=bolt priority=5\n');
          continue;
        }
        const req = JSON.parse(line);
        calls.push(req.method);
        sock.write(JSON.stringify({ id: req.id, ok: true, result: replies[req.method] ?? {} }) + '\n');
      }
    });
    sock.on('error', () => {});
  });
  return new Promise((resolve) => fake.listen(socketPath, resolve));
}

function freePort() {
  return new Promise((resolve) => {
    const s = net.createServer().listen(0, '127.0.0.1', () => {
      const { port } = s.address();
      s.close(() => resolve(port));
    });
  });
}

before(async () => {
  await startFakeCmux();
  const port = await freePort();
  base = `http://127.0.0.1:${port}`;
  bridge = spawn(
    process.execPath,
    ['cmux-bridge.mjs', '--host', '127.0.0.1', '--port', String(port), '--allow-non-tailnet'],
    {
      cwd: path.dirname(fileURLToPath(import.meta.url)),
      env: {
        PATH: process.env.PATH,
        HOME: dir,
        CMUX_BRIDGE_TOKEN: TOKEN,
        CMUX_SOCKET_PATH: socketPath,
        CMUX_BRIDGE_CONFIG_DIR: path.join(dir, 'config'),
        SHANNON_UPLOADS_DIR: path.join(dir, 'uploads'),
      },
      stdio: ['ignore', 'pipe', 'pipe'],
    },
  );
  let output = '';
  await new Promise((resolve, reject) => {
    const onData = (d) => {
      output += d;
      if (output.includes('listening on')) resolve();
    };
    bridge.stdout.on('data', onData);
    bridge.stderr.on('data', onData);
    bridge.on('exit', (code) => reject(new Error(`bridge exited (${code}): ${output}`)));
    setTimeout(() => reject(new Error(`bridge did not start: ${output}`)), 10000);
  });
});

after(() => {
  bridge?.kill();
  fake?.close();
  fs.rmSync(dir, { recursive: true, force: true });
});

function call(p, { method = 'GET', body, token = TOKEN } = {}) {
  return fetch(base + p, {
    method,
    headers: {
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...(body ? { 'content-type': 'application/json' } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
}

test('refuses requests without the right token', async () => {
  assert.equal((await call('/health', { token: null })).status, 401);
  assert.equal((await call('/health', { token: 'wrong-token-0123456789abcdef' })).status, 401);
});

test('reports health, with cmux reachable', async () => {
  const res = await call('/health');
  assert.equal(res.status, 200);
  const json = await res.json();
  assert.equal(json.ok, true);
  assert.equal(json.cmux, true);
});

test('forwards allowlisted methods to cmux', async () => {
  const res = await call('/rpc', { method: 'POST', body: { method: 'system.ping' } });
  assert.equal(res.status, 200);
  assert.deepEqual((await res.json()).result, { pong: true });
});

test('refuses methods outside the allowlist without reaching cmux', async () => {
  const seen = calls.length;
  for (const method of ['browser.eval', 'app.quit', 'settings.set', '__proto__']) {
    const res = await call('/rpc', { method: 'POST', body: { method } });
    assert.equal(res.status, 403, method);
  }
  for (const m of ['browser.eval', 'app.quit', 'settings.set', '__proto__']) {
    assert.ok(!calls.slice(seen).includes(m), m);
  }
});

test('serves the home screen state from cmux', async () => {
  const res = await call('/state');
  assert.equal(res.status, 200);
  const { result } = await res.json();
  assert.equal(result.workspaces.workspaces[0].id, 'WS-1');
  assert.deepEqual(result.notifications, []);
  assert.deepEqual(result.statuses['WS-1'], [
    { key: 'claude-code', value: 'Running', icon: 'bolt', color: null, priority: 5 },
  ]);
});

test('serves only images from the uploads folder', async () => {
  for (const p of ['/etc/hosts', path.join(dir, 'cmux.sock'), '../../etc/passwd']) {
    const res = await call(`/upload/file?path=${encodeURIComponent(p)}`);
    assert.equal(res.status, 404, p);
  }
});

test('stores an upload and deletes it again', async () => {
  const res = await fetch(`${base}/upload?name=${encodeURIComponent('../../evil name.png')}`, {
    method: 'POST',
    headers: { authorization: `Bearer ${TOKEN}`, 'content-type': 'application/octet-stream' },
    body: Buffer.from('not really a png'),
  });
  assert.equal(res.status, 200);
  const saved = (await res.json()).result;
  assert.ok(saved.path.startsWith(path.join(dir, 'uploads') + path.sep), saved.path);
  assert.ok(!path.basename(saved.path).includes('/'));
  const del = await call('/upload/delete', { method: 'POST', body: { path: saved.path } });
  assert.equal((await del.json()).result.deleted, true);
  assert.equal(fs.existsSync(saved.path), false);
});

test('answers 404 for unknown routes', async () => {
  assert.equal((await call('/nope')).status, 404);
});
