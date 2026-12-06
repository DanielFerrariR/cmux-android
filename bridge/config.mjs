// The bridge's settings: command-line flags, the cmux socket and its
// password, the bearer token, and which addresses count as the tailnet.

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';

const HOME = os.homedir();
export const CONFIG_DIR = process.env.CMUX_BRIDGE_CONFIG_DIR || path.join(HOME, '.config', 'cmux-bridge');
export const STATE_DIR = path.join(HOME, '.local', 'state', 'cmux');

export function readTrimmed(file) {
  try {
    const v = fs.readFileSync(file, 'utf8').trim();
    return v || null;
  } catch {
    return null;
  }
}

export function parseArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (!a.startsWith('--')) continue;
    const [k, inline] = a.slice(2).split('=', 2);
    if (inline !== undefined) out[k] = inline;
    else if (argv[i + 1] && !argv[i + 1].startsWith('--')) out[k] = argv[++i];
    else out[k] = 'true';
  }
  return out;
}

export function resolveSocketPath(args) {
  return (
    args.socket ||
    process.env.CMUX_SOCKET_PATH ||
    readTrimmed(path.join(STATE_DIR, 'last-socket-path')) ||
    path.join(STATE_DIR, 'cmux.sock')
  );
}

export function resolveSocketPassword() {
  return (
    process.env.CMUX_SOCKET_PASSWORD ||
    readTrimmed(path.join(CONFIG_DIR, 'socket-password')) ||
    readTrimmed(path.join(STATE_DIR, 'socket-control-password'))
  );
}

export function resolveToken() {
  const t = process.env.CMUX_BRIDGE_TOKEN || readTrimmed(path.join(CONFIG_DIR, 'token'));
  if (!t) {
    console.error(
      `No bridge token. Run "shannon-bridge setup", or set CMUX_BRIDGE_TOKEN, or write one to ${path.join(CONFIG_DIR, 'token')}`,
    );
    process.exit(2);
  }
  if (t.length < 24) {
    console.error('Bridge token is too short (need >= 24 chars).');
    process.exit(2);
  }
  return t;
}

export function isTailnetAddress(addr) {
  if (!addr) return false;
  let a = addr;
  if (a.startsWith('::ffff:')) a = a.slice(7);
  if (net.isIPv4(a)) {
    const [p0, p1] = a.split('.').map(Number);
    return p0 === 100 && p1 >= 64 && p1 <= 127; // 100.64.0.0/10 (CGNAT, Tailscale)
  }
  if (net.isIPv6(a)) return a.toLowerCase().startsWith('fd7a:115c:a1e0:');
  return false;
}

export function findTailscaleIPv4() {
  const candidates = [
    'tailscale',
    '/Applications/Tailscale.app/Contents/MacOS/Tailscale',
    '/opt/homebrew/bin/tailscale',
    '/usr/local/bin/tailscale',
  ];
  for (const bin of candidates) {
    try {
      const out = execFileSync(bin, ['ip', '-4'], { encoding: 'utf8', timeout: 4000, stdio: ['ignore', 'pipe', 'ignore'] });
      const ip = out.split(/\s+/).find((x) => isTailnetAddress(x));
      if (ip) return ip;
    } catch {
      /* try next */
    }
  }
  for (const addrs of Object.values(os.networkInterfaces())) {
    for (const a of addrs || []) {
      if (a.family === 'IPv4' && isTailnetAddress(a.address)) return a.address;
    }
  }
  return null;
}
