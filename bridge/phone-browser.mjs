// A hidden, phone-sized browser on the Mac for the phone's browser tabs.
//
// The Mac's browser pane renders pages at the pane's size, and changing that
// would change what the Mac shows. So each browser tab the phone views gets a
// copy in a headless Chrome run by the bridge, laid out at the phone's
// screen size as a mobile page. It opens the URL of the Mac's tab and follows
// it when the Mac's tab moves to another page; taps, scrolls and typing from
// the phone act on the copy only. It runs on the Mac, so localhost works.
// Logins made in it persist in its own profile, separate from the Mac tab's.

import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const CHROME_PATHS = [
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/Applications/Chromium.app/Contents/MacOS/Chromium',
  '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
  '/Applications/Brave Browser.app/Contents/MacOS/Brave Browser',
];
const PROFILE_DIR = path.join(os.homedir(), '.config', 'cmux-bridge', 'phone-browser');
const MOBILE_UA =
  'Mozilla/5.0 (Linux; Android 15; Pixel) AppleWebKit/537.36 (KHTML, like Gecko) ' +
  'Chrome/131.0.0.0 Mobile Safari/537.36';
const PAGE_IDLE_MS = 5 * 60 * 1000; // close a copy nobody looked at for this long
const CHROME_IDLE_MS = 10 * 60 * 1000; // quit Chrome when no copies are left this long

/// The copy only opens web pages (localhost included), never file: or
/// browser-internal URLs.
function isWebUrl(url) {
  if (typeof url !== 'string') return false;
  try {
    const { protocol } = new URL(url);
    return protocol === 'http:' || protocol === 'https:';
  } catch {
    return false;
  }
}

export function chromePath() {
  return CHROME_PATHS.find((p) => fs.existsSync(p)) ?? null;
}

class Cdp {
  constructor(ws) {
    this.ws = ws;
    this.nextId = 1;
    this.pending = new Map();
    ws.addEventListener('message', (ev) => {
      let msg;
      try {
        msg = JSON.parse(typeof ev.data === 'string' ? ev.data : Buffer.from(ev.data).toString('utf8'));
      } catch {
        return;
      }
      if (msg.id == null) return;
      const p = this.pending.get(msg.id);
      if (!p) return;
      this.pending.delete(msg.id);
      clearTimeout(p.timer);
      if (msg.error) p.reject(new Error(msg.error.message || 'CDP error'));
      else p.resolve(msg.result ?? {});
    });
    ws.addEventListener('close', () => {
      for (const p of this.pending.values()) {
        clearTimeout(p.timer);
        p.reject(new Error('browser closed'));
      }
      this.pending.clear();
      this.closed = true;
    });
  }

  send(method, params = {}, sessionId, timeoutMs = 15000) {
    if (this.closed) return Promise.reject(new Error('browser closed'));
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`${method} timed out`));
      }, timeoutMs);
      this.pending.set(id, { resolve, reject, timer });
      this.ws.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
    });
  }
}

export class PhoneBrowser {
  /// [macUrl] returns the current URL of the Mac's browser tab.
  constructor({ macUrl, log = () => {} }) {
    this.macUrl = macUrl;
    this.log = log;
    this.proc = null;
    this.cdp = null;
    this.starting = null;
    this.pages = new Map(); // surface id → {sessionId, targetId, w, h, dpr, syncedUrl, lastUsed}
    this.idleTimer = setInterval(() => this.#reapIdle(), 30 * 1000);
    this.idleTimer.unref();
    this.emptySince = Date.now();
  }

  async #ensureChrome() {
    if (this.cdp && !this.cdp.closed) return this.cdp;
    if (this.starting) return this.starting;
    this.starting = (async () => {
      if (typeof WebSocket !== 'function') {
        throw Object.assign(
          new Error(`Browser tabs need Node 22 or newer on the Mac (the bridge runs Node ${process.versions.node})`),
          { status: 501 },
        );
      }
      const bin = chromePath();
      if (!bin) throw Object.assign(new Error('Google Chrome is not installed on the Mac'), { status: 501 });
      fs.mkdirSync(PROFILE_DIR, { recursive: true, mode: 0o700 });
      const proc = spawn(
        bin,
        [
          '--headless=new',
          '--remote-debugging-port=0',
          '--remote-debugging-address=127.0.0.1',
          `--user-data-dir=${PROFILE_DIR}`,
          '--no-first-run',
          '--no-default-browser-check',
          '--hide-scrollbars',
          '--mute-audio',
          'about:blank',
        ],
        { stdio: ['ignore', 'ignore', 'pipe'] },
      );
      const wsUrl = await new Promise((resolve, reject) => {
        let buf = '';
        const timer = setTimeout(() => reject(new Error('Chrome did not start')), 15000);
        proc.stderr.on('data', (d) => {
          buf += d.toString();
          const m = /DevTools listening on (ws:\/\/\S+)/.exec(buf);
          if (m) {
            clearTimeout(timer);
            resolve(m[1]);
          }
        });
        proc.on('exit', (code) => {
          clearTimeout(timer);
          reject(new Error(`Chrome exited (${code})`));
        });
      });
      proc.stderr.resume();
      proc.on('exit', () => {
        if (this.proc === proc) {
          this.proc = null;
          this.cdp = null;
          this.pages.clear();
        }
      });
      const ws = new WebSocket(wsUrl);
      await new Promise((resolve, reject) => {
        ws.addEventListener('open', resolve, { once: true });
        ws.addEventListener('error', () => reject(new Error('could not connect to Chrome')), { once: true });
      });
      this.proc = proc;
      this.cdp = new Cdp(ws);
      this.log('phone browser: Chrome started');
      return this.cdp;
    })();
    try {
      return await this.starting;
    } finally {
      this.starting = null;
    }
  }

  async #page(surfaceId, { width, height, dpr } = {}) {
    const cdp = await this.#ensureChrome();
    let pg = this.pages.get(surfaceId);
    if (!pg) {
      const { targetId } = await cdp.send('Target.createTarget', { url: 'about:blank' });
      const { sessionId } = await cdp.send('Target.attachToTarget', { targetId, flatten: true });
      pg = { targetId, sessionId, w: 0, h: 0, dpr: 0, syncedUrl: null, lastUsed: Date.now() };
      this.pages.set(surfaceId, pg);
      await cdp.send('Page.enable', {}, sessionId);
      await cdp.send('Network.setUserAgentOverride', { userAgent: MOBILE_UA, platform: 'Android' }, sessionId);
      await cdp.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 }, sessionId);
    }
    pg.lastUsed = Date.now();
    if (width && height) {
      const w = Math.max(1, Math.min(4096, Math.round(width)));
      const h = Math.max(1, Math.min(4096, Math.round(height)));
      // Sharp on the phone, but capped so frames stay small over the tailnet.
      const d = Math.max(1, Math.min(2.5, Number(dpr) || 2));
      if (w !== pg.w || h !== pg.h || d !== pg.dpr) {
        await cdp.send(
          'Emulation.setDeviceMetricsOverride',
          { width: w, height: h, deviceScaleFactor: d, mobile: true },
          pg.sessionId,
        );
        Object.assign(pg, { w, h, dpr: d });
      }
    }
    return { cdp, pg };
  }

  async #eval(cdp, pg, expression) {
    const r = await cdp.send('Runtime.evaluate', { expression, returnByValue: true }, pg.sessionId);
    return r?.result?.value;
  }

  /// A frame of the copy at the phone's size, after following the Mac tab
  /// to a new page if it moved.
  async shot(surfaceId, { width, height, dpr }) {
    const { cdp, pg } = await this.#page(surfaceId, { width, height, dpr });
    const mac = await this.macUrl(surfaceId).catch(() => null);
    // Only web pages: a file: or chrome: page would expose the Mac's files
    // or browser internals to the phone.
    if (mac && mac !== pg.syncedUrl && isWebUrl(mac)) {
      pg.syncedUrl = mac;
      await cdp.send('Page.navigate', { url: mac }, pg.sessionId);
      await new Promise((r) => setTimeout(r, 400));
    }
    const shot = await cdp.send('Page.captureScreenshot', { format: 'jpeg', quality: 70 }, pg.sessionId);
    const info = (await this.#eval(cdp, pg, 'JSON.stringify({url:location.href,title:document.title})').catch(
      () => null,
    )) ?? '{}';
    const { url = null, title = null } = JSON.parse(info);
    return { jpeg_base64: shot.data, url, title, css_width: pg.w, css_height: pg.h };
  }

  async tap(surfaceId, x, y) {
    const { cdp, pg } = await this.#page(surfaceId);
    const pt = [{ x: Number(x), y: Number(y), id: 1 }];
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt }, pg.sessionId);
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }, pg.sessionId);
    return { ok: true };
  }

  async scroll(surfaceId, dx, dy) {
    const { cdp, pg } = await this.#page(surfaceId);
    await cdp.send(
      'Input.dispatchMouseEvent',
      {
        type: 'mouseWheel',
        x: Math.round(pg.w / 2),
        y: Math.round(pg.h / 2),
        deltaX: Number(dx) || 0,
        deltaY: Number(dy) || 0,
      },
      pg.sessionId,
    );
    return { ok: true };
  }

  async type(surfaceId, text) {
    if (typeof text !== 'string') throw Object.assign(new Error('text required'), { status: 400 });
    const { cdp, pg } = await this.#page(surfaceId);
    await cdp.send('Input.insertText', { text }, pg.sessionId);
    return { ok: true };
  }

  async key(surfaceId, key) {
    const { cdp, pg } = await this.#page(surfaceId);
    const keys = {
      Enter: { code: 'Enter', windowsVirtualKeyCode: 13, text: '\r' },
      Backspace: { code: 'Backspace', windowsVirtualKeyCode: 8 },
      Tab: { code: 'Tab', windowsVirtualKeyCode: 9 },
      Escape: { code: 'Escape', windowsVirtualKeyCode: 27 },
    };
    const k = keys[key];
    if (!k) throw Object.assign(new Error('unsupported key'), { status: 400 });
    await cdp.send('Input.dispatchKeyEvent', { type: 'keyDown', key, ...k }, pg.sessionId);
    await cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', key, code: k.code, windowsVirtualKeyCode: k.windowsVirtualKeyCode }, pg.sessionId);
    return { ok: true };
  }

  async nav(surfaceId, action, url) {
    const { cdp, pg } = await this.#page(surfaceId);
    switch (action) {
      case 'back':
        await this.#eval(cdp, pg, 'history.back()');
        break;
      case 'forward':
        await this.#eval(cdp, pg, 'history.forward()');
        break;
      case 'reload':
        await cdp.send('Page.reload', {}, pg.sessionId);
        break;
      case 'navigate':
        if (!isWebUrl(url)) {
          throw Object.assign(new Error('invalid url'), { status: 400 });
        }
        await cdp.send('Page.navigate', { url }, pg.sessionId);
        break;
      default:
        throw Object.assign(new Error('unknown action'), { status: 400 });
    }
    return { ok: true };
  }

  async #reapIdle() {
    const now = Date.now();
    for (const [sid, pg] of this.pages) {
      if (now - pg.lastUsed > PAGE_IDLE_MS) {
        this.pages.delete(sid);
        this.cdp?.send('Target.closeTarget', { targetId: pg.targetId }).catch(() => {});
      }
    }
    if (this.pages.size) {
      this.emptySince = now;
    } else if (this.proc && now - this.emptySince > CHROME_IDLE_MS) {
      this.log('phone browser: idle, quitting Chrome');
      this.close();
    }
  }

  close() {
    this.pages.clear();
    try {
      this.proc?.kill();
    } catch {
      /* already gone */
    }
    this.proc = null;
    this.cdp = null;
  }
}
