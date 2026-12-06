#!/usr/bin/env node
// cmux-bridge: exposes a small, allowlisted slice of the cmux control socket
// over HTTP so the Android app can reach it across a Tailscale tailnet.
//
// Security model:
//   * listens only on the Tailscale address (100.64.0.0/10 / fd7a:115c:a1e0::/48)
//   * rejects peers that are not tailnet addresses
//   * every request needs `Authorization: Bearer <token>`
//   * only allowlisted socket methods are forwarded; arbitrary JS / file reads are never exposed
//   * for the compose box it lists command names and a project's file names
//     (never contents), and keeps attachments from the phone in one uploads
//     folder, the only place it writes (see composer.mjs)
//
// No dependencies: Node >= 18.

import http from 'node:http';
import net from 'node:net';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { PhoneBrowser } from './phone-browser.mjs';
import * as composer from './composer.mjs';

const VERSION = '0.1.0';
const HOME = os.homedir();
const CONFIG_DIR = process.env.CMUX_BRIDGE_CONFIG_DIR || path.join(HOME, '.config', 'cmux-bridge');
const STATE_DIR = path.join(HOME, '.local', 'state', 'cmux');

function log(...args) {
  console.log(new Date().toISOString(), ...args);
}

function readTrimmed(file) {
  try {
    const v = fs.readFileSync(file, 'utf8').trim();
    return v || null;
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------

function parseArgs(argv) {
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

const args = parseArgs(process.argv.slice(2));

function resolveSocketPath() {
  return (
    args.socket ||
    process.env.CMUX_SOCKET_PATH ||
    readTrimmed(path.join(STATE_DIR, 'last-socket-path')) ||
    path.join(STATE_DIR, 'cmux.sock')
  );
}

function resolveSocketPassword() {
  return (
    process.env.CMUX_SOCKET_PASSWORD ||
    readTrimmed(path.join(CONFIG_DIR, 'socket-password')) ||
    readTrimmed(path.join(STATE_DIR, 'socket-control-password'))
  );
}

function resolveToken() {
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

function isTailnetAddress(addr) {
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

function findTailscaleIPv4() {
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

const SOCKET_PATH = resolveSocketPath();
const TOKEN = resolveToken();
const PORT = Number(args.port || process.env.CMUX_BRIDGE_PORT || 7799);
const ALLOW_NON_TAILNET = args['allow-non-tailnet'] === 'true' || process.env.CMUX_BRIDGE_ALLOW_NON_TAILNET === '1';

// ---------------------------------------------------------------------------
// cmux socket client (newline-delimited JSON, optional `auth <password>` line)
// ---------------------------------------------------------------------------

class SocketConnection {
  constructor(name) {
    this.name = name;
    this.sock = null;
    this.buf = '';
    this.pending = new Map();
    this.connecting = null;
    this.nextId = 1;
    this.lineHandler = null; // used by streaming connections
  }

  get inflight() {
    return this.pending.size;
  }

  async ensure() {
    if (this.sock && !this.sock.destroyed) return;
    if (this.connecting) return this.connecting;
    this.connecting = new Promise((resolve, reject) => {
      const s = net.createConnection(SOCKET_PATH);
      let authed = false;
      const password = resolveSocketPassword();
      const fail = (err) => {
        this.connecting = null;
        reject(err);
      };
      s.setEncoding('utf8');
      s.once('error', fail);
      s.once('connect', () => {
        if (!password) {
          authed = true;
          s.removeListener('error', fail);
          this.attach(s);
          this.connecting = null;
          resolve();
          return;
        }
        let authBuf = '';
        const onData = (chunk) => {
          authBuf += chunk;
          const nl = authBuf.indexOf('\n');
          if (nl < 0) return;
          const line = authBuf.slice(0, nl).trim();
          const rest = authBuf.slice(nl + 1);
          s.removeListener('data', onData);
          if (line.startsWith('ERROR:') && !line.includes("Unknown command 'auth'")) {
            s.destroy();
            fail(new Error(`socket auth failed: ${line}`));
            return;
          }
          authed = true;
          s.removeListener('error', fail);
          this.attach(s);
          if (rest) this.onData(rest);
          this.connecting = null;
          resolve();
        };
        s.on('data', onData);
        s.write(`auth ${password}\n`);
      });
      setTimeout(() => {
        if (!authed) {
          s.destroy();
          fail(new Error('socket connect timeout'));
        }
      }, 5000).unref();
    });
    return this.connecting;
  }

  attach(s) {
    this.sock = s;
    this.buf = '';
    s.on('data', (chunk) => this.onData(chunk));
    s.on('error', (err) => log(`[${this.name}] socket error: ${err.message}`));
    s.on('close', () => {
      this.sock = null;
      for (const { reject, timer } of this.pending.values()) {
        clearTimeout(timer);
        reject(Object.assign(new Error('cmux socket closed'), { code: 'socket_closed' }));
      }
      this.pending.clear();
      if (this.onClose) this.onClose();
    });
  }

  onData(chunk) {
    this.buf += chunk;
    let nl;
    while ((nl = this.buf.indexOf('\n')) >= 0) {
      const line = this.buf.slice(0, nl);
      this.buf = this.buf.slice(nl + 1);
      if (!line.trim()) continue;
      if (this.lineHandler) {
        this.lineHandler(line);
        continue;
      }
      let msg;
      try {
        msg = JSON.parse(line);
      } catch {
        log(`[${this.name}] non-JSON line: ${line.slice(0, 200)}`);
        if (line.startsWith('ERROR:')) {
          // Legacy text error (e.g. access denied): fail everything on this connection.
          const err = Object.assign(new Error(line.slice(6).trim()), { code: 'cmux_access' });
          for (const p of this.pending.values()) {
            clearTimeout(p.timer);
            p.reject(err);
          }
          this.pending.clear();
          this.sock?.destroy();
        }
        continue;
      }
      const p = this.pending.get(String(msg.id));
      if (!p) continue;
      this.pending.delete(String(msg.id));
      clearTimeout(p.timer);
      if (msg.ok === false || msg.error) {
        const e = msg.error || {};
        p.reject(Object.assign(new Error(e.message || 'cmux error'), { code: e.code || 'cmux_error', data: e.data }));
      } else {
        p.resolve(msg.result);
      }
    }
  }

  async call(method, params = {}, timeoutMs = 15000) {
    await this.ensure();
    const id = `${this.name}-${this.nextId++}`;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(Object.assign(new Error(`timeout calling ${method}`), { code: 'timeout' }));
      }, timeoutMs);
      this.pending.set(id, { resolve, reject, timer });
      this.sock.write(JSON.stringify({ id, method, params }) + '\n');
    });
  }
}

class SocketPool {
  constructor(size) {
    this.conns = Array.from({ length: size }, (_, i) => new SocketConnection(`c${i}`));
  }
  call(method, params, timeoutMs) {
    const conn = this.conns.reduce((a, b) => (b.inflight < a.inflight ? b : a));
    return conn.call(method, params, timeoutMs);
  }
}

const pool = new SocketPool(4);
const cmux = (method, params, timeoutMs) => pool.call(method, params, timeoutMs);

const phoneBrowser = new PhoneBrowser({
  macUrl: async (surfaceId) => (await cmux('browser.url.get', { surface_id: surfaceId }))?.url ?? null,
  log,
});
for (const sig of ['SIGTERM', 'SIGINT']) {
  process.on(sig, () => {
    phoneBrowser.close();
    process.exit(0);
  });
}
process.on('exit', () => phoneBrowser.close());

// ---------------------------------------------------------------------------
// Allowlist
// ---------------------------------------------------------------------------

const ALLOWED_METHODS = new Set([
  'system.ping',
  'system.tree',
  'system.capabilities',
  'mobile.workspace.list',
  'extension.sidebar.snapshot',
  // terminals
  // A replay with viewport params joins as a phone-sized viewer (only when the
  // user turns on "Fit to phone" for that tab); disconnect gives the size back.
  'terminal.replay',
  'terminal.participant.disconnect',
  'terminal.paste',
  'terminal.scroll',
  'surface.read_text',
  'surface.send_text',
  'surface.send_key',
  'surface.input_state',
  // structure
  'workspace.list',
  'workspace.create',
  'workspace.close',
  'workspace.rename',
  'workspace.select',
  'workspace.status.get',
  'workspace.group.create',
  'workspace.group.add',
  'workspace.group.remove',
  'workspace.group.rename',
  'workspace.group.ungroup',
  'workspace.group.move',
  'workspace.reorder',
  'surface.list',
  'surface.create',
  'surface.close',
  'surface.focus',
  'surface.action',
  'tab.action',
  'pane.list',
  'pane.create',
  // browser (read / navigation; input goes through /browser/* helpers)
  'browser.url.get',
  'browser.get.title',
  'browser.back',
  'browser.forward',
  'browser.reload',
  'browser.navigate',
  'browser.press',
  // notifications & feed
  'notification.list',
  'notification.mark_read',
  'notification.clear',
  'notification.feed.list',
  'feed.list',
]);

// ---------------------------------------------------------------------------
// Theme cache: terminal.replay responses carry the live cmux terminal theme.
// ---------------------------------------------------------------------------

let theme = null; // { revision, theme }
const sseClients = new Set();

function noteTheme(result) {
  const grid = result && result.render_grid;
  if (!grid || !grid.terminal_theme) return;
  const t = grid.terminal_theme;
  const key = JSON.stringify([t.background, t.foreground, t.cursor, (t.palette || []).slice(0, 16)]);
  if (!theme || theme.key !== key) {
    theme = { key, revision: grid.terminal_theme_revision ?? null, theme: t, updated_at: new Date().toISOString() };
    broadcast('theme', { theme: t, revision: theme.revision });
  }
}

async function refreshThemeFromAnyTerminal() {
  try {
    const list = await cmux('mobile.workspace.list', {});
    for (const ws of list.workspaces || []) {
      for (const t of ws.terminals || []) {
        if (!t.is_ready) continue;
        const r = await cmux('terminal.replay', { surface_id: t.id }, 8000);
        noteTheme(r);
        return;
      }
    }
  } catch (e) {
    log('theme refresh failed:', e.message);
  }
}

// ---------------------------------------------------------------------------
// Events: subscribe to cmux notification events and fan out over SSE.
// ---------------------------------------------------------------------------

function broadcast(event, data) {
  const payload = `event: ${event}\ndata: ${JSON.stringify(data)}\n\n`;
  for (const res of sseClients) {
    try {
      res.write(payload);
    } catch {
      sseClients.delete(res);
    }
  }
}

let lastEventSeq = null;
let eventsConn = null;

async function startEventStream() {
  const conn = new SocketConnection('events');
  eventsConn = conn;
  const retry = 2000;
  const restart = () => {
    if (eventsConn !== conn) return;
    eventsConn = null;
    setTimeout(startEventStream, retry);
  };
  conn.onClose = restart;
  try {
    await conn.ensure();
  } catch (e) {
    log('events: connect failed:', e.message);
    restart();
    return;
  }
  conn.lineHandler = (line) => {
    let frame;
    try {
      frame = JSON.parse(line);
    } catch {
      return;
    }
    if (frame.ok === false) {
      log('events: stream refused:', JSON.stringify(frame.error || frame));
      return;
    }
    if (frame.type !== 'event') return;
    if (typeof frame.seq === 'number') lastEventSeq = frame.seq;
    handleEvent(frame).catch((e) => log('events: handler error', e.message));
  };
  const params = { include_heartbeats: false, categories: ['notification'] };
  if (lastEventSeq != null) params.after_seq = lastEventSeq;
  conn.sock.write(JSON.stringify({ id: 'events-1', method: 'events.stream', params }) + '\n');
  log('events: subscribed to notification events');
}

const recentNotificationIds = new Set();

async function handleEvent(frame) {
  const name = frame.name || '';
  if (name === 'notification.created') {
    const id = frame.payload && frame.payload.notification_id;
    if (!id || recentNotificationIds.has(id)) return;
    recentNotificationIds.add(id);
    if (recentNotificationIds.size > 500) recentNotificationIds.delete(recentNotificationIds.values().next().value);
    // The event stream redacts title/body; fetch the full record.
    let n = null;
    try {
      const list = await cmux('notification.list', {});
      n = (list.notifications || []).find((x) => x.id === id) || null;
    } catch {
      /* fall through with partial info */
    }
    broadcast('notification', {
      id,
      title: n?.title ?? null,
      subtitle: n?.subtitle ?? null,
      body: n?.body ?? null,
      tab_title: n?.tab_title ?? null,
      workspace_id: n?.workspace_id ?? frame.workspace_id ?? null,
      surface_id: n?.surface_id ?? frame.surface_id ?? null,
      created_at: n?.created_at ?? frame.occurred_at,
    });
  } else if (name.startsWith('notification.')) {
    broadcast('notification_state', { name, workspace_id: frame.workspace_id ?? null, surface_id: frame.surface_id ?? null });
  }
}

// ---------------------------------------------------------------------------
// Helpers for markdown & browser tabs
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Agent transcripts: lets the phone render a Claude Code conversation natively,
// laid out for its own width, without resizing the Mac terminal.

const CLAUDE_SESSIONS_FILE = path.join(HOME, '.cmuxterm', 'claude-hook-sessions.json');
const CLAUDE_PROJECTS_DIR = path.join(HOME, '.claude', 'projects');
const TRANSCRIPT_TAIL_BYTES = 8 * 1024 * 1024;
const TRANSCRIPT_MAX_MESSAGES = 400;

/** The transcript file of the Claude session cmux says is active in a terminal. */
function transcriptPathFor(surfaceUuid) {
  let data;
  try {
    data = JSON.parse(fs.readFileSync(CLAUDE_SESSIONS_FILE, 'utf8'));
  } catch {
    return null;
  }
  const want = String(surfaceUuid).toUpperCase();
  const active = Object.entries(data.activeSessionsBySurface || {}).find(([k]) => k.toUpperCase() === want)?.[1];
  const sessionId = typeof active === 'string' ? active : active?.sessionId;
  const rec = sessionId ? data.sessions?.[sessionId] : null;
  const file = rec?.transcriptPath;
  if (typeof file !== 'string' || !file.endsWith('.jsonl')) return null;
  // Only ever read Claude's own transcript directory.
  let real;
  try {
    real = fs.realpathSync(file);
  } catch {
    return null;
  }
  const root = fs.realpathSync(CLAUDE_PROJECTS_DIR);
  if (!real.startsWith(root + path.sep)) return null;
  return { file: real, sessionId };
}

function textOf(content) {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return '';
  return content
    .map((b) => (b?.type === 'text' ? b.text : b?.type === 'image' ? '[image]' : ''))
    .filter(Boolean)
    .join('\n');
}

function cleanUserText(t) {
  // Pasted text is wrapped in a tag the Mac doesn't show.
  t = t.replace(/<\/?pasted_content[^>]*>\n?/g, '');
  const bash = /<bash-input>([\s\S]*?)<\/bash-input>/.exec(t);
  if (bash) return '! ' + bash[1].trim();
  if (/^\s*<(bash-stdout|bash-stderr|local-command-stdout|local-command-caveat|system-reminder|task-notification)/.test(t)) {
    return null;
  }
  const cmd = /<command-name>([\s\S]*?)<\/command-name>/.exec(t);
  if (cmd) {
    const cmdArgs = /<command-args>([\s\S]*?)<\/command-args>/.exec(t)?.[1]?.trim();
    return cmd[1].trim() + (cmdArgs ? ' ' + cmdArgs : '');
  }
  return t.trim() || null;
}

/** One short line describing a tool call, like Claude Code's "⏺ Bash(…)". */
function toolSummary(name, input = {}) {
  const pick =
    input.description || input.command || input.file_path || input.path || input.pattern ||
    input.url || input.query || input.prompt || input.skill || input.subject ||
    input.element || input.target || input.text || input.key || input.filename || '';
  const short = String(pick).replace(/\s+/g, ' ').trim();
  // MCP tools are named mcp__<server>__<tool>: show "server · tool".
  const mcp = /^mcp__(.+?)__(.+)$/.exec(String(name || ''));
  if (mcp) name = `${mcp[1]} · ${mcp[2]}`;
  return { name: String(name || 'tool'), summary: short.length > 300 ? short.slice(0, 300) + '…' : short };
}

/** Claude's questions (AskUserQuestion) as markdown: each with its options
 * while unanswered, or with the answer given, like the Mac's review screen. */
function questionsText(questions, answers) {
  if (!Array.isArray(questions)) return '';
  return questions
    .map((q) => {
      const head = q.header ? `**${q.header}.** ` : '';
      const lines = [`${head}${q.question ?? ''}`];
      const answer = answers?.[q.question];
      if (answer != null) {
        lines.push('', `→ **${answer}**`);
      } else if (Array.isArray(q.options)) {
        lines.push('');
        q.options.forEach((o, i) => {
          lines.push(`${i + 1}. **${o.label ?? ''}**${o.description ? ': ' + o.description : ''}`);
        });
      }
      return lines.join('\n');
    })
    .join('\n\n');
}

/** Parses a transcript. A subagent's own file has only sidechain entries,
 * which the main session's file skips. */
function parseTranscript(text, { sidechain = false } = {}) {
  const out = [];
  const tools = new Map();
  // Everything shown for a tool call, by its id. Claude Code can record the
  // same call again (after a rewind or resume): the latest one wins.
  const shown = new Map();
  const show = (id, ...msgs) => {
    if (!shown.has(id)) shown.set(id, []);
    shown.get(id).push(...msgs);
    out.push(...msgs);
  };
  const forget = (id) => {
    for (const m of shown.get(id) ?? []) m.dropped = true;
    shown.delete(id);
  };
  for (const line of text.split('\n')) {
    if (!line.trim()) continue;
    let e;
    try {
      e = JSON.parse(line);
    } catch {
      continue;
    }
    if (e.isSidechain && !sidechain) continue;
    const m = e.message || {};
    const at = e.timestamp || null;
    // A message typed while Claude was working: Claude Code queues it and
    // records it as an attachment, not as a user entry.
    if (e.type === 'attachment' && e.attachment?.type === 'queued_command') {
      const a = e.attachment;
      if (a.commandMode !== 'prompt') continue; // task notifications etc.
      const raw = typeof a.typed === 'string' ? a.typed : textOf(a.prompt);
      const t = cleanUserText(raw ?? '');
      if (t) out.push({ role: 'user', text: t, at: a.timestamp || at });
      continue;
    }
    if (e.type === 'user') {
      if (Array.isArray(m.content) && m.content.some((b) => b?.type === 'tool_result')) {
        for (const b of m.content) {
          const t = b?.type === 'tool_result' ? tools.get(b.tool_use_id) : null;
          if (!t) continue;
          if (t.questions) {
            // Show the answers in place of the options.
            const answers = e.toolUseResult?.answers;
            t.text = questionsText(t.questions, answers && typeof answers === 'object' ? answers : null);
            if (b.is_error) t.text += '\n\n*Not answered.*';
            delete t.questions;
          } else if (t.plan) {
            delete t.plan;
            show(b.tool_use_id, { role: 'event', text: b.is_error ? 'Plan not approved' : 'Plan approved', at });
          } else if (b.is_error) {
            t.error = true;
          }
        }
        continue;
      }
      if (e.isCompactSummary) {
        out.push({ role: 'event', text: 'Conversation compacted', at });
        continue;
      }
      if (e.isMeta) continue;
      const t = cleanUserText(textOf(m.content));
      if (t) out.push({ role: 'user', text: t, at });
    } else if (e.type === 'assistant' && Array.isArray(m.content)) {
      for (const b of m.content) {
        if (b?.type === 'text' && b.text?.trim()) {
          out.push({ role: 'assistant', text: b.text, at });
        } else if (b?.type === 'tool_use' && b.name === 'AskUserQuestion' && Array.isArray(b.input?.questions)) {
          // The questions themselves, not a bare tool line; the answers
          // replace the options once given.
          forget(b.id);
          const t = { role: 'assistant', text: questionsText(b.input.questions, null), at, questions: b.input.questions };
          tools.set(b.id, t);
          show(b.id, t);
        } else if (b?.type === 'tool_use' && b.name === 'ExitPlanMode' && typeof b.input?.plan === 'string') {
          // The plan Claude asks to approve, readable on the phone.
          forget(b.id);
          const t = { role: 'assistant', text: b.input.plan, at, plan: true };
          tools.set(b.id, t);
          show(b.id, { role: 'event', text: 'Plan', at }, t);
        } else if (b?.type === 'tool_use') {
          forget(b.id);
          const t = { role: 'tool', ...toolSummary(b.name, b.input), at };
          tools.set(b.id, t);
          show(b.id, t);
        }
      }
    }
  }
  const kept = out.filter((m) => !m.dropped);
  for (const m of kept) {
    delete m.questions;
    delete m.plan;
  }
  return kept.slice(-TRANSCRIPT_MAX_MESSAGES);
}

// A subagent still counts as running when its file changed this recently,
// in case Claude Code never marks it finished (killed, or the session quit).
const SUBAGENT_STALE_MS = 60 * 60 * 1000;
const AGENT_ID_RE = /^[A-Za-z0-9_-]{1,64}$/;

/** Claude Code writes each subagent's conversation next to the session's own
 * transcript: <session>/subagents/agent-<id>.jsonl, with a .meta.json. */
function subagentsDir(t) {
  return path.join(path.dirname(t.file), t.sessionId, 'subagents');
}

/** The session's running subagents, newest first, like the list Claude Code
 * shows while it waits for background agents. */
function listSubagents(t) {
  const dir = subagentsDir(t);
  let names;
  try {
    names = fs.readdirSync(dir);
  } catch {
    return [];
  }
  const now = Date.now();
  const out = [];
  for (const n of names) {
    const id = /^agent-(.+)\.meta\.json$/.exec(n)?.[1];
    if (!id || !AGENT_ID_RE.test(id)) continue;
    let meta, st;
    try {
      meta = JSON.parse(fs.readFileSync(path.join(dir, n), 'utf8'));
      st = fs.statSync(path.join(dir, `agent-${id}.jsonl`));
    } catch {
      continue;
    }
    if (meta.finished || now - st.mtimeMs > SUBAGENT_STALE_MS) continue;
    out.push({
      id,
      name: String(meta.name || meta.agentType || 'agent'),
      description: typeof meta.description === 'string' ? meta.description : '',
      at: st.mtimeMs,
    });
  }
  return out.sort((a, b) => b.at - a.at).slice(0, 20);
}

/** The transcript of one subagent of the session, only inside its folder. */
function subagentFile(t, agentId) {
  if (!AGENT_ID_RE.test(agentId)) throw httpError(400, 'bad agent id');
  let real;
  try {
    real = fs.realpathSync(path.join(subagentsDir(t), `agent-${agentId}.jsonl`));
  } catch {
    throw httpError(404, 'agent not found');
  }
  const root = fs.realpathSync(CLAUDE_PROJECTS_DIR);
  if (!real.startsWith(root + path.sep)) throw httpError(404, 'agent not found');
  return real;
}

/** The conversation in a terminal: the Claude session's own, or with [agent],
 * one of its subagents'. Always lists the running subagents. */
/**
 * The folder a terminal works in: its Claude session's cwd when one is
 * running there, else its workspace's directory.
 */
async function surfaceCwd(surfaceId) {
  const found = await findSurface(surfaceId);
  if (!found || found.surface.kind !== 'terminal') throw httpError(404, 'terminal not found');
  try {
    const data = JSON.parse(fs.readFileSync(CLAUDE_SESSIONS_FILE, 'utf8'));
    const want = String(found.surface.surface_id || surfaceId).toUpperCase();
    const active = Object.entries(data.activeSessionsBySurface || {}).find(([k]) => k.toUpperCase() === want)?.[1];
    const sessionId = typeof active === 'string' ? active : active?.sessionId;
    const cwd = sessionId ? data.sessions?.[sessionId]?.cwd : null;
    if (typeof cwd === 'string' && path.isAbsolute(cwd)) return cwd;
  } catch {
    /* fall back to the terminal's directory */
  }
  // Only workspaces report a directory: the focused terminal's.
  const cwd = found.surface.current_directory || found.ws.current_directory;
  return typeof cwd === 'string' && path.isAbsolute(cwd) ? cwd : null;
}

// Lists change rarely and the phone asks each time a picker opens.
const completionCache = new Map();

async function completions(surfaceId, kind) {
  const cwd = await surfaceCwd(surfaceId);
  const key = `${kind}:${cwd}`;
  const hit = completionCache.get(key);
  if (hit && Date.now() - hit.at < 15000) return hit.value;
  let value;
  if (kind === 'commands') value = { cwd, commands: composer.listCommands(cwd) };
  else if (kind === 'files') value = { cwd, ...composer.listFiles(cwd) };
  else throw httpError(400, 'kind must be commands or files');
  completionCache.set(key, { at: Date.now(), value });
  return value;
}

function readRaw(req, limit) {
  return new Promise((resolve, reject) => {
    let size = 0;
    const chunks = [];
    req.on('data', (c) => {
      size += c.length;
      if (size > limit) {
        reject(httpError(413, `file too large (limit ${Math.round(limit / 1048576)} MB)`));
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

async function readTranscript(surfaceId, since, agent) {
  const found = await findSurface(surfaceId);
  if (!found || found.surface.kind !== 'terminal') throw httpError(404, 'terminal not found');
  const t = transcriptPathFor(found.surface.surface_id || surfaceId);
  if (!t) return { available: false };
  const agents = listSubagents(t);
  const file = agent ? subagentFile(t, agent) : t.file;
  const st = fs.statSync(file);
  const version = `${t.sessionId}:${agent || ''}:${st.size}:${Math.floor(st.mtimeMs)}`;
  if (since && since === version) return { available: true, unchanged: true, version, agents };
  const start = Math.max(0, st.size - TRANSCRIPT_TAIL_BYTES);
  const fd = fs.openSync(file, 'r');
  try {
    const buf = Buffer.alloc(st.size - start);
    fs.readSync(fd, buf, 0, buf.length, start);
    let text = buf.toString('utf8');
    if (start > 0) text = text.slice(text.indexOf('\n') + 1); // drop the partial first line
    return {
      available: true,
      version,
      session_id: t.sessionId,
      truncated: start > 0,
      agents,
      messages: parseTranscript(text, { sidechain: !!agent }),
    };
  } finally {
    fs.closeSync(fd);
  }
}

// cmux's own sidebar colors (Settings > Workspace Colors / Notifications), so
// the phone highlights exactly like the Mac sidebar. Unset values mean "use
// the accent color".
const CMUX_DEFAULTS_DOMAIN = 'com.cmuxterm.app';
const APPEARANCE_KEYS = {
  selection: 'sidebarSelectionColorHex',
  badge: 'sidebarNotificationBadgeColorHex',
  flash: 'notificationPaneFlashColorHex',
};
let appearanceCache = { at: 0, value: null };

const HEX_RE = /^#?[0-9a-fA-F]{6}$/;
const asHex = (v) => (typeof v === 'string' && HEX_RE.test(v.trim()) ? '#' + v.trim().replace(/^#/, '') : null);

function readDefault(key, domain = CMUX_DEFAULTS_DOMAIN) {
  try {
    const readArgs = domain ? ['read', domain, key] : ['read', '-g', key];
    return execFileSync('/usr/bin/defaults', readArgs, {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
      timeout: 2000,
    }).trim();
  } catch {
    return null; // not set
  }
}

// cmux.json is JSONC: drop comments and trailing commas before parsing.
function readCmuxJson() {
  try {
    const t = fs.readFileSync(path.join(HOME, '.config/cmux/cmux.json'), 'utf8');
    let out = '';
    for (let i = 0, inStr = false; i < t.length; i++) {
      const c = t[i];
      if (inStr) {
        out += c;
        if (c === '\\') out += t[++i] ?? '';
        else if (c === '"') inStr = false;
      } else if (c === '"') {
        inStr = true;
        out += c;
      } else if (t.startsWith('//', i)) {
        const j = t.indexOf('\n', i);
        i = j < 0 ? t.length : j - 1;
      } else if (t.startsWith('/*', i)) {
        const j = t.indexOf('*/', i + 2);
        i = j < 0 ? t.length : j + 1;
      } else out += c;
    }
    return JSON.parse(out.replace(/,(\s*[}\]])/g, '$1'));
  } catch {
    return null;
  }
}

// macOS accent colors (dark appearance) by AppleAccentColor; unset is blue.
const MAC_ACCENTS = {
  '-1': '#98989D', 0: '#FF453A', 1: '#FF9F0A', 2: '#FFD60A', 3: '#32D74B',
  4: '#0A84FF', 5: '#BF5AF2', 6: '#FF375F',
};

// cmux's app accent (app.accentColor): "cmux" (cmux blue, the default),
// "system" (the macOS accent) or a hex. It colors what the three settings
// above don't override, such as the unread dots and rings. Null = cmux blue.
function readAccent() {
  const v = readCmuxJson()?.app?.accentColor ?? readDefault('accentColor');
  if (asHex(v)) return asHex(v);
  if (v === 'custom') return asHex(readDefault('accentColorCustomHex'));
  if (v === 'system') return MAC_ACCENTS[readDefault('AppleAccentColor', null) ?? 4] ?? MAC_ACCENTS[4];
  return null;
}

function readAppearance() {
  if (Date.now() - appearanceCache.at < 5000) return appearanceCache.value;
  const value = {};
  for (const [name, key] of Object.entries(APPEARANCE_KEYS)) value[name] = asHex(readDefault(key));
  value.accent = readAccent();
  appearanceCache = { at: Date.now(), value };
  return value;
}

async function findSurface(surfaceId) {
  const list = await cmux('mobile.workspace.list', {});
  for (const ws of list.workspaces || []) {
    for (const s of ws.surfaces || []) {
      if (s.surface_id === surfaceId) return { ws, surface: s };
    }
  }
  return null;
}

const MARKDOWN_EXT = new Set(['.md', '.markdown', '.mdx', '.mdown', '.txt']);

async function readMarkdown(surfaceId) {
  const found = await findSurface(surfaceId);
  if (!found) throw httpError(404, 'surface not found');
  const p = found.surface.file_path;
  if (!p) throw httpError(404, 'surface has no file');
  if (!MARKDOWN_EXT.has(path.extname(p).toLowerCase())) throw httpError(403, 'not a markdown file');
  const st = fs.statSync(p);
  if (st.size > 2 * 1024 * 1024) throw httpError(413, 'file too large');
  return { path: p, title: found.surface.title, mtime_ms: st.mtimeMs, content: fs.readFileSync(p, 'utf8') };
}

function browserScript(body) {
  return `(()=>{try{${body}}catch(e){return JSON.stringify({error:String(e)})}})()`;
}

async function browserEval(surfaceId, body) {
  const r = await cmux('browser.eval', { surface_id: surfaceId, script: browserScript(body) }, 10000);
  if (typeof r?.value === 'string') {
    try {
      return JSON.parse(r.value);
    } catch {
      return r.value;
    }
  }
  return r?.value ?? null;
}

async function browserShot(surfaceId) {
  const [shot, metrics] = await Promise.all([
    cmux('browser.screenshot', { surface_id: surfaceId }, 15000),
    browserEval(
      surfaceId,
      'return JSON.stringify({w:innerWidth,h:innerHeight,dpr:devicePixelRatio,sx:scrollX,sy:scrollY,title:document.title,url:location.href})',
    ).catch(() => null),
  ]);
  // cmux writes each screenshot to a temp file too; remove ours so polling doesn't pile them up.
  if (shot?.path && /cmux-browser-screenshots/.test(shot.path)) fs.rm(shot.path, { force: true }, () => {});
  let url = metrics?.url || null;
  if (!url) {
    try {
      url = (await cmux('browser.url.get', { surface_id: surfaceId }))?.url ?? null;
    } catch {
      /* ignore */
    }
  }
  return {
    png_base64: shot?.png_base64 ?? null,
    url,
    title: metrics?.title ?? null,
    css_width: metrics?.w ?? null,
    css_height: metrics?.h ?? null,
    device_pixel_ratio: metrics?.dpr ?? null,
  };
}

function num(v, name) {
  const n = Number(v);
  if (!Number.isFinite(n)) throw httpError(400, `invalid ${name}`);
  return n;
}

async function browserTap(surfaceId, x, y) {
  x = num(x, 'x');
  y = num(y, 'y');
  return browserEval(
    surfaceId,
    `const e=document.elementFromPoint(${x},${y});if(!e)return JSON.stringify({hit:null});` +
      `const t=e.closest('a,button,input,textarea,select,label,summary,[role=button],[onclick],[tabindex]')||e;` +
      `if(t.focus)t.focus();t.click();return JSON.stringify({hit:t.tagName})`,
  );
}

async function browserScroll(surfaceId, dx, dy) {
  dx = num(dx ?? 0, 'dx');
  dy = num(dy ?? 0, 'dy');
  return browserEval(surfaceId, `scrollBy(${dx},${dy});return JSON.stringify({sx:scrollX,sy:scrollY})`);
}

async function browserType(surfaceId, text) {
  if (typeof text !== 'string') throw httpError(400, 'text required');
  const t = JSON.stringify(text);
  return browserEval(
    surfaceId,
    `const e=document.activeElement;if(!e||e===document.body)return JSON.stringify({typed:false});` +
      `if(e.isContentEditable){document.execCommand('insertText',false,${t});}` +
      `else if('value' in e){const s=e.selectionStart??e.value.length,en=e.selectionEnd??e.value.length;` +
      `e.value=e.value.slice(0,s)+${t}+e.value.slice(en);e.selectionStart=e.selectionEnd=s+${t}.length;` +
      `e.dispatchEvent(new Event('input',{bubbles:true}));}` +
      `return JSON.stringify({typed:true})`,
  );
}

// ---------------------------------------------------------------------------
// HTTP server
// ---------------------------------------------------------------------------

function httpError(status, message) {
  return Object.assign(new Error(message), { status });
}

function sendJson(res, status, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' });
  res.end(body);
}

function readBody(req, limit = 1024 * 1024) {
  return new Promise((resolve, reject) => {
    let size = 0;
    const chunks = [];
    req.on('data', (c) => {
      size += c.length;
      if (size > limit) {
        reject(httpError(413, 'body too large'));
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => {
      if (!chunks.length) return resolve({});
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString('utf8')));
      } catch {
        reject(httpError(400, 'invalid JSON body'));
      }
    });
    req.on('error', reject);
  });
}

function authorized(req) {
  const h = req.headers.authorization || '';
  const m = /^Bearer\s+(.+)$/i.exec(h);
  if (!m) return false;
  const a = Buffer.from(m[1].trim());
  const b = Buffer.from(TOKEN);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

// Sidebar status entries ("claude-code · Reading …", "Running", "Idle") only
// come from the socket's text command `list_status`, which answers in lines:
// `key=value icon=… color=… priority=…`, or "No status entries".
function listStatus(workspaceId) {
  return new Promise((resolve) => {
    const s = net.createConnection(SOCKET_PATH);
    const password = resolveSocketPassword();
    let buf = '';
    let sent = false;
    let idle = null;
    const finish = () => {
      s.destroy();
      resolve(parseStatusLines(buf));
    };
    const send = () => {
      sent = true;
      buf = '';
      s.write(`list_status --tab=${workspaceId}\n`);
    };
    s.setEncoding('utf8');
    s.on('error', () => resolve([]));
    s.on('connect', () => (password ? s.write(`auth ${password}\n`) : send()));
    s.on('data', (chunk) => {
      if (!sent) {
        if (chunk.includes('\n')) send();
        return;
      }
      buf += chunk;
      clearTimeout(idle);
      idle = setTimeout(finish, 60);
    });
    setTimeout(finish, 3000).unref();
  });
}

const STATUS_ATTRS = /\s(icon|color|priority|work|url|format)=(\S+)/g;

function parseStatusLines(text) {
  const out = [];
  for (const raw of text.split('\n')) {
    const line = raw.trimEnd();
    const eq = line.indexOf('=');
    if (eq <= 0 || line.startsWith('ERROR') || line.startsWith('No status')) continue;
    const key = line.slice(0, eq);
    let rest = line.slice(eq + 1);
    const attrs = {};
    // Attributes trail the value; peel them off from the end.
    let m;
    const found = [...rest.matchAll(STATUS_ATTRS)];
    if (found.length) {
      const first = found[0].index;
      for (m of found) attrs[m[1]] = m[2];
      rest = rest.slice(0, first);
    }
    out.push({
      key,
      value: rest.trim(),
      icon: attrs.icon ?? null,
      color: attrs.color ?? null,
      priority: attrs.priority ? Number(attrs.priority) : 0,
    });
  }
  return out.sort((a, b) => b.priority - a.priority);
}

async function route(req, res) {
  const url = new URL(req.url, 'http://bridge');
  const p = url.pathname;

  if (p === '/health' && req.method === 'GET') {
    let cmuxOk = false;
    try {
      cmuxOk = !!(await cmux('system.ping', {}, 3000))?.pong;
    } catch {
      /* report below */
    }
    return sendJson(res, 200, { ok: true, version: VERSION, cmux: cmuxOk, host: os.hostname() });
  }

  if (p === '/rpc' && req.method === 'POST') {
    const body = await readBody(req);
    const method = body.method;
    if (typeof method !== 'string' || !ALLOWED_METHODS.has(method)) {
      return sendJson(res, 403, { ok: false, error: { code: 'forbidden', message: `method not allowed: ${method}` } });
    }
    const params = body.params && typeof body.params === 'object' ? body.params : {};
    const result = await cmux(method, params, method === 'terminal.replay' ? 10000 : 15000);
    if (method === 'terminal.replay') noteTheme(result);
    return sendJson(res, 200, { ok: true, result });
  }

  if (p === '/state' && req.method === 'GET') {
    const [workspaces, sidebar, notifications] = await Promise.all([
      cmux('mobile.workspace.list', {}),
      cmux('extension.sidebar.snapshot', {}).catch(() => null),
      cmux('notification.list', {}).catch(() => ({ notifications: [] })),
    ]);
    if (!theme) await refreshThemeFromAnyTerminal();
    const ids = (workspaces?.workspaces || []).map((w) => w.id).filter(Boolean);
    const statuses = Object.fromEntries(
      await Promise.all(ids.map(async (id) => [id, await listStatus(id)])),
    );
    return sendJson(res, 200, {
      ok: true,
      result: {
        workspaces,
        sidebar,
        statuses,
        notifications: notifications.notifications || [],
        theme: theme?.theme ?? null,
        appearance: readAppearance(),
      },
    });
  }

  if (p === '/theme' && req.method === 'GET') {
    if (!theme || url.searchParams.get('refresh') === '1') await refreshThemeFromAnyTerminal();
    return sendJson(res, 200, { ok: true, result: { theme: theme?.theme ?? null, revision: theme?.revision ?? null } });
  }

  if (p === '/markdown' && req.method === 'GET') {
    const sid = url.searchParams.get('surface_id');
    if (!sid) throw httpError(400, 'surface_id required');
    return sendJson(res, 200, { ok: true, result: await readMarkdown(sid) });
  }

  if (p === '/transcript' && req.method === 'GET') {
    const sid = url.searchParams.get('surface_id');
    if (!sid) throw httpError(400, 'surface_id required');
    return sendJson(res, 200, { ok: true, result: await readTranscript(sid, url.searchParams.get('since'), url.searchParams.get('agent')) });
  }

  if (p === '/complete' && req.method === 'GET') {
    const sid = url.searchParams.get('surface_id');
    if (!sid) throw httpError(400, 'surface_id required');
    return sendJson(res, 200, { ok: true, result: await completions(sid, url.searchParams.get('kind')) });
  }

  // Attachments from the phone: the body is the file itself.
  if (p === '/upload' && req.method === 'POST') {
    const data = await readRaw(req, composer.UPLOAD_LIMIT);
    if (!data.length) throw httpError(400, 'empty file');
    const saved = composer.saveUpload(url.searchParams.get('name'), data);
    log(`upload: ${saved.name} (${saved.size} bytes)`);
    return sendJson(res, 200, { ok: true, result: saved });
  }

  if (p === '/upload/delete' && req.method === 'POST') {
    const body = await readBody(req);
    return sendJson(res, 200, { ok: true, result: { deleted: composer.deleteUpload(body.path) } });
  }

  // Thumbnails in the chat: only images, only from the uploads folder.
  if (p === '/upload/file' && req.method === 'GET') {
    const file = composer.uploadPath(url.searchParams.get('path'));
    const type = file && composer.IMAGE_TYPES[path.extname(file).toLowerCase()];
    if (!type) throw httpError(404, 'not an uploaded image');
    res.writeHead(200, { 'content-type': type, 'cache-control': 'private, max-age=86400' });
    fs.createReadStream(file).pipe(res);
    return;
  }

  if (p.startsWith('/browser/') && req.method === 'POST') {
    const body = await readBody(req);
    const sid = body.surface_id;
    if (typeof sid !== 'string' || !sid) throw httpError(400, 'surface_id required');
    const found = await findSurface(sid);
    if (!found || found.surface.kind !== 'browser') throw httpError(404, 'browser surface not found');
    let result;
    switch (p) {
      case '/browser/shot':
        result = await browserShot(sid);
        break;
      case '/browser/tap':
        result = await browserTap(sid, body.x, body.y);
        break;
      case '/browser/scroll':
        result = await browserScroll(sid, body.dx, body.dy);
        break;
      case '/browser/type':
        result = await browserType(sid, body.text);
        break;
      default:
        throw httpError(404, 'unknown browser action');
    }
    return sendJson(res, 200, { ok: true, result });
  }

  // The phone's own phone-sized copy of a browser tab (see phone-browser.mjs).
  if (p.startsWith('/phone-browser/') && req.method === 'POST') {
    const body = await readBody(req);
    const sid = body.surface_id;
    if (typeof sid !== 'string' || !sid) throw httpError(400, 'surface_id required');
    const found = await findSurface(sid);
    if (!found || found.surface.kind !== 'browser') throw httpError(404, 'browser surface not found');
    let result;
    switch (p) {
      case '/phone-browser/shot':
        result = await phoneBrowser.shot(sid, {
          width: num(body.width, 'width'),
          height: num(body.height, 'height'),
          dpr: body.dpr,
        });
        break;
      case '/phone-browser/tap':
        result = await phoneBrowser.tap(sid, num(body.x, 'x'), num(body.y, 'y'));
        break;
      case '/phone-browser/scroll':
        result = await phoneBrowser.scroll(sid, num(body.dx ?? 0, 'dx'), num(body.dy ?? 0, 'dy'));
        break;
      case '/phone-browser/type':
        result = await phoneBrowser.type(sid, body.text);
        break;
      case '/phone-browser/key':
        result = await phoneBrowser.key(sid, body.key);
        break;
      case '/phone-browser/nav':
        result = await phoneBrowser.nav(sid, body.action, body.url);
        break;
      default:
        throw httpError(404, 'unknown phone browser action');
    }
    return sendJson(res, 200, { ok: true, result });
  }

  if (p === '/window/shot' && req.method === 'POST') {
    const r = await cmux('window.screenshot', { format: 'jpg', quality: 0.7, max_width: 1600 }, 15000);
    let b64 = r?.png_base64 || r?.jpg_base64 || r?.image_base64 || r?.base64 || null;
    const file = r?.path || r?.out || null;
    if (!b64 && file && fs.existsSync(file)) {
      b64 = fs.readFileSync(file).toString('base64');
    }
    if (file && file.startsWith(os.tmpdir())) fs.rm(file, { force: true }, () => {});
    return sendJson(res, 200, { ok: true, result: { image_base64: b64 } });
  }

  if (p === '/events' && req.method === 'GET') {
    res.writeHead(200, {
      'content-type': 'text/event-stream',
      'cache-control': 'no-store',
      connection: 'keep-alive',
      'x-accel-buffering': 'no',
    });
    res.write(`event: hello\ndata: ${JSON.stringify({ version: VERSION, theme: theme?.theme ?? null })}\n\n`);
    sseClients.add(res);
    const ping = setInterval(() => res.write(`event: ping\ndata: {}\n\n`), 20000);
    req.on('close', () => {
      clearInterval(ping);
      sseClients.delete(res);
    });
    return;
  }

  throw httpError(404, 'not found');
}

const server = http.createServer(async (req, res) => {
  const peer = req.socket.remoteAddress;
  if (!ALLOW_NON_TAILNET && !isTailnetAddress(peer)) {
    req.socket.destroy();
    return;
  }
  if (!authorized(req)) {
    return sendJson(res, 401, { ok: false, error: { code: 'unauthorized', message: 'missing or invalid token' } });
  }
  try {
    await route(req, res);
  } catch (e) {
    const status = e.status || (e.code === 'timeout' ? 504 : 502);
    if (!res.headersSent) {
      sendJson(res, status, { ok: false, error: { code: e.code || 'error', message: e.message, data: e.data ?? null } });
    } else {
      res.end();
    }
  }
});

// ---------------------------------------------------------------------------
// Start
// ---------------------------------------------------------------------------

let host = args.host || process.env.CMUX_BRIDGE_HOST || null;
if (!host) {
  // Tailscale may still be starting at login; retry for a while.
  for (let i = 0; i < 30 && !host; i++) {
    host = findTailscaleIPv4();
    if (!host) await new Promise((r) => setTimeout(r, 2000));
  }
}
if (!host) {
  console.error('Could not find a Tailscale IPv4 address. Is Tailscale connected? (or pass --host)');
  process.exit(3);
}
if (!ALLOW_NON_TAILNET && !isTailnetAddress(host)) {
  console.error(`Refusing to listen on non-tailnet address ${host} (pass --allow-non-tailnet to override).`);
  process.exit(3);
}

server.listen(PORT, host, () => {
  log(`cmux-bridge ${VERSION} listening on http://${host}:${PORT} (socket ${SOCKET_PATH})`);
});
server.on('error', (e) => {
  console.error('server error:', e.message);
  process.exit(4);
});

startEventStream();
refreshThemeFromAnyTerminal();
composer.pruneUploads();
setInterval(() => composer.pruneUploads(), 6 * 3600 * 1000).unref();
// Keep the theme fresh even when nobody is viewing a terminal (theme changes on the Mac).
setInterval(() => {
  if (sseClients.size > 0) refreshThemeFromAnyTerminal();
}, 5000).unref();

for (const sig of ['SIGINT', 'SIGTERM']) {
  process.on(sig, () => {
    log(`received ${sig}, exiting`);
    process.exit(0);
  });
}
