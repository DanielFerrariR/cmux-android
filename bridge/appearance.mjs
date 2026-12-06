// The Mac's look for the phone: cmux's sidebar colors and the macOS accent.

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const HOME = os.homedir();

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

export function readAppearance() {
  if (Date.now() - appearanceCache.at < 5000) return appearanceCache.value;
  const value = {};
  for (const [name, key] of Object.entries(APPEARANCE_KEYS)) value[name] = asHex(readDefault(key));
  value.accent = readAccent();
  appearanceCache = { at: Date.now(), value };
  return value;
}
