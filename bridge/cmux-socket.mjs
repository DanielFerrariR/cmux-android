// Client for the cmux control socket: newline-delimited JSON requests and
// replies, with an optional `auth <password>` first line.

import net from 'node:net';

const config = {
  socketPath: null,
  password: () => null,
  log: () => {},
};

/** Sets where the socket is, how to read its password, and where to log. */
export function configure({ socketPath, password, log }) {
  Object.assign(config, { socketPath, password, log });
}

export class SocketConnection {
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
      const s = net.createConnection(config.socketPath);
      let authed = false;
      const password = config.password();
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
    s.on('error', (err) => config.log(`[${this.name}] socket error: ${err.message}`));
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
        config.log(`[${this.name}] non-JSON line: ${line.slice(0, 200)}`);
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

export class SocketPool {
  constructor(size) {
    this.conns = Array.from({ length: size }, (_, i) => new SocketConnection(`c${i}`));
  }
  call(method, params, timeoutMs) {
    const conn = this.conns.reduce((a, b) => (b.inflight < a.inflight ? b : a));
    return conn.call(method, params, timeoutMs);
  }
}
