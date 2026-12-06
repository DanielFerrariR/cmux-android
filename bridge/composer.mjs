// What the phone's compose box needs from the Mac:
//   * the "/" list: Claude Code's commands, plus the skills and custom
//     commands installed for the user, the project and enabled plugins
//   * the "@" list: the names of the files in the session's project
//   * attachments: photos and files sent from the phone, kept in one folder
//
// Everything here is read-only except the uploads folder, which is the only
// place the bridge ever writes files. File contents are never listed.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';

const HOME = os.homedir();
const CLAUDE_DIR = path.join(HOME, '.claude');

export const UPLOADS_DIR = process.env.SHANNON_UPLOADS_DIR || path.join(HOME, '.local', 'share', 'shannon', 'uploads');
export const UPLOAD_LIMIT = 25 * 1024 * 1024;
const UPLOAD_KEEP_DAYS = 30;
const MAX_FILES = 20000;

// ---------------------------------------------------------------------------
// "/" commands
// ---------------------------------------------------------------------------

/** Claude Code's own commands, which aren't files on disk. */
export const BUILTIN_COMMANDS = [
  ['add-dir', 'Add another working directory'],
  ['agents', 'Manage subagents'],
  ['clear', 'Clear the conversation and start fresh'],
  ['code-review', 'Review the current diff or a PR for bugs'],
  ['compact', 'Summarize the conversation to free up context'],
  ['config', 'Open settings'],
  ['context', 'Show what is using the context window'],
  ['cost', 'Show the cost and duration of this session'],
  ['doctor', 'Check the Claude Code installation'],
  ['exit', 'Exit Claude Code'],
  ['export', 'Export the conversation'],
  ['help', 'Show help'],
  ['hooks', 'Manage hooks'],
  ['init', 'Write a CLAUDE.md for this project'],
  ['mcp', 'Manage MCP servers'],
  ['memory', 'Edit memory files'],
  ['model', 'Choose the model'],
  ['permissions', 'Manage tool permissions'],
  ['resume', 'Resume an earlier conversation'],
  ['review', 'Review a pull request'],
  ['rewind', 'Go back to an earlier point in the conversation'],
  ['security-review', 'Security review of the pending changes'],
  ['simplify', 'Clean up the changed code without changing behavior'],
  ['status', 'Show version, model and account'],
  ['usage', 'Show plan usage limits'],
].map(([name, description]) => ({ name, description, source: 'Claude Code' }));

/**
 * The `name`, `description` and `user-invocable` fields of a markdown file's
 * YAML front matter. Handles plain, quoted and folded (`>`, `|`) values,
 * which is all skills and commands use for these fields.
 */
export function frontMatter(text) {
  const m = /^---\r?\n([\s\S]*?)\r?\n---/.exec(text);
  if (!m) return {};
  const lines = m[1].split(/\r?\n/);
  const out = {};
  for (let i = 0; i < lines.length; i++) {
    const kv = /^([A-Za-z][\w-]*):\s*(.*)$/.exec(lines[i]);
    if (!kv) continue;
    const [, key, raw] = kv;
    let value = raw.trim();
    if (/^[>|][+-]?$/.test(value)) {
      const parts = [];
      while (i + 1 < lines.length && (/^\s+\S/.test(lines[i + 1]) || lines[i + 1].trim() === '')) {
        parts.push(lines[++i].trim());
      }
      value = parts.join(value.startsWith('|') ? '\n' : ' ').trim();
    } else if (/^(["']).*\1$/.test(value)) {
      value = value.slice(1, -1);
      if (raw.trim().startsWith('"')) value = value.replace(/\\"/g, '"');
    }
    out[key] = value;
  }
  return out;
}

function readHead(file, bytes = 8192) {
  try {
    const fd = fs.openSync(file, 'r');
    try {
      const buf = Buffer.alloc(bytes);
      const n = fs.readSync(fd, buf, 0, bytes, 0);
      return buf.subarray(0, n).toString('utf8');
    } finally {
      fs.closeSync(fd);
    }
  } catch {
    return '';
  }
}

function oneLine(s, max = 160) {
  const t = String(s || '').replace(/\s+/g, ' ').trim();
  return t.length > max ? t.slice(0, max - 1) + '…' : t;
}

/** Skills in `<dir>/<name>/SKILL.md`. */
function skillsIn(dir, source, prefix = '') {
  let entries;
  try {
    entries = fs.readdirSync(dir, { withFileTypes: true });
  } catch {
    return [];
  }
  const out = [];
  for (const e of entries) {
    if (!e.isDirectory() && !e.isSymbolicLink()) continue;
    const fm = frontMatter(readHead(path.join(dir, e.name, 'SKILL.md')));
    if (!fm.name && !fs.existsSync(path.join(dir, e.name, 'SKILL.md'))) continue;
    if (String(fm['user-invocable']).toLowerCase() === 'false') continue;
    out.push({ name: prefix + (fm.name || e.name), description: oneLine(fm.description), source });
  }
  return out;
}

/** Custom commands in `<dir>/**.md`; a subfolder becomes `folder:name`. */
function commandsIn(dir, source, prefix = '') {
  const out = [];
  const walk = (d, ns, depth) => {
    let entries;
    try {
      entries = fs.readdirSync(d, { withFileTypes: true });
    } catch {
      return;
    }
    for (const e of entries) {
      const full = path.join(d, e.name);
      if (e.isDirectory() && depth < 3) walk(full, ns ? `${ns}:${e.name}` : e.name, depth + 1);
      else if (e.isFile() && e.name.endsWith('.md')) {
        const base = e.name.slice(0, -3);
        const fm = frontMatter(readHead(full));
        let description = fm.description;
        if (!description) {
          const body = readHead(full, 1024).replace(/^---[\s\S]*?---/, '');
          description = body.split('\n').find((l) => l.trim()) || '';
        }
        out.push({ name: prefix + (ns ? `${ns}:${base}` : base), description: oneLine(description), source });
      }
    }
  };
  walk(dir, '', 0);
  return out;
}

function readJson(file) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch {
    return null;
  }
}

/** Skills and commands of the plugins enabled in the user's settings. */
function pluginCommands() {
  const enabled = readJson(path.join(CLAUDE_DIR, 'settings.json'))?.enabledPlugins || {};
  const installed = readJson(path.join(CLAUDE_DIR, 'plugins', 'installed_plugins.json'))?.plugins || {};
  const out = [];
  for (const [key, installs] of Object.entries(installed)) {
    if (enabled[key] !== true) continue;
    const dir = Array.isArray(installs) ? installs[0]?.installPath : installs?.installPath;
    if (typeof dir !== 'string') continue;
    const plugin = readJson(path.join(dir, '.claude-plugin', 'plugin.json'))?.name || key.split('@')[0];
    out.push(...skillsIn(path.join(dir, 'skills'), plugin, `${plugin}:`));
    out.push(...commandsIn(path.join(dir, 'commands'), plugin, `${plugin}:`));
  }
  return out;
}

/** Every "/" entry for a session in [cwd]; later sources don't repeat names. */
export function listCommands(cwd) {
  const all = [];
  if (cwd) {
    all.push(...skillsIn(path.join(cwd, '.claude', 'skills'), 'Project'));
    all.push(...commandsIn(path.join(cwd, '.claude', 'commands'), 'Project'));
  }
  all.push(...skillsIn(path.join(CLAUDE_DIR, 'skills'), 'Personal'));
  all.push(...commandsIn(path.join(CLAUDE_DIR, 'commands'), 'Personal'));
  all.push(...pluginCommands());
  all.push(...BUILTIN_COMMANDS);
  const seen = new Set();
  return all
    .filter((c) => c.name && !seen.has(c.name) && seen.add(c.name))
    .sort((a, b) => a.name.localeCompare(b.name));
}

// ---------------------------------------------------------------------------
// "@" files
// ---------------------------------------------------------------------------

const SKIP_DIRS = new Set(['.git', 'node_modules', '.build', 'build', 'dist', 'Pods', '.dart_tool', '.next', 'DerivedData', '__pycache__', '.venv', 'venv']);

/** Folders above the files, so "@app/" can be picked too. */
function withDirs(files) {
  const dirs = new Set();
  for (const f of files) {
    let i = f.lastIndexOf('/');
    while (i > 0) {
      const d = f.slice(0, i);
      if (dirs.has(d)) break;
      dirs.add(d);
      i = d.lastIndexOf('/');
    }
  }
  return [...[...dirs].map((d) => d + '/'), ...files];
}

/** Paths in [cwd], relative to it: git's list when it's a repo, else a walk. */
export function listFiles(cwd) {
  if (!cwd || !path.isAbsolute(cwd)) return { files: [], truncated: false };
  let st;
  try {
    st = fs.statSync(cwd);
  } catch {
    return { files: [], truncated: false };
  }
  if (!st.isDirectory()) return { files: [], truncated: false };
  try {
    const out = execFileSync('git', ['-C', cwd, 'ls-files', '--cached', '--others', '--exclude-standard', '-z'], {
      encoding: 'utf8',
      timeout: 5000,
      maxBuffer: 64 * 1024 * 1024,
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    const files = [...new Set(out.split('\0').filter(Boolean))];
    const truncated = files.length > MAX_FILES;
    return { files: withDirs(files.slice(0, MAX_FILES)), truncated };
  } catch {
    // Not a git repository: walk it, skipping the usual heavy folders.
  }
  const files = [];
  const walk = (dir, rel, depth) => {
    if (files.length >= MAX_FILES || depth > 8) return;
    let entries;
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const e of entries) {
      if (files.length >= MAX_FILES) return;
      if (e.name === '.DS_Store') continue;
      const r = rel ? `${rel}/${e.name}` : e.name;
      if (e.isDirectory()) {
        if (!SKIP_DIRS.has(e.name)) walk(path.join(dir, e.name), r, depth + 1);
      } else if (e.isFile()) files.push(r);
    }
  };
  walk(cwd, '', 0);
  return { files: withDirs(files), truncated: files.length >= MAX_FILES };
}

// ---------------------------------------------------------------------------
// Attachments
// ---------------------------------------------------------------------------

/** A file name safe on the command line: no spaces, no leading dot or @. */
export function safeName(name) {
  const base = path.basename(String(name || 'file'));
  const ext = path.extname(base).toLowerCase().replace(/[^.a-z0-9]/g, '').slice(0, 10);
  let stem = base.slice(0, base.length - path.extname(base).length);
  stem = stem.replace(/[^A-Za-z0-9._-]+/g, '-').replace(/^[-.]+|[-.]+$/g, '').slice(0, 60);
  return (stem || 'file') + ext;
}

/** Saves an attachment and returns its path; the bridge chooses the name. */
export function saveUpload(name, data) {
  const day = new Date().toISOString().slice(0, 10);
  const dir = path.join(UPLOADS_DIR, day);
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  const id = crypto.randomBytes(3).toString('hex');
  const file = path.join(dir, `${id}-${safeName(name)}`);
  fs.writeFileSync(file, data, { mode: 0o600, flag: 'wx' });
  return { path: file, name: path.basename(file), size: data.length };
}

/** [p] resolved, if it is a file inside the uploads folder; else null. */
export function uploadPath(p) {
  if (typeof p !== 'string' || !path.isAbsolute(p)) return null;
  let real, root;
  try {
    real = fs.realpathSync(p);
    root = fs.realpathSync(UPLOADS_DIR);
  } catch {
    return null;
  }
  if (!real.startsWith(root + path.sep)) return null;
  return fs.statSync(real).isFile() ? real : null;
}

export function deleteUpload(p) {
  const real = uploadPath(p);
  if (!real) return false;
  fs.rmSync(real, { force: true });
  return true;
}

/** Removes the day folders older than [UPLOAD_KEEP_DAYS]. */
export function pruneUploads(now = Date.now()) {
  let days;
  try {
    days = fs.readdirSync(UPLOADS_DIR);
  } catch {
    return 0;
  }
  const cutoff = new Date(now - UPLOAD_KEEP_DAYS * 86400000).toISOString().slice(0, 10);
  let removed = 0;
  for (const d of days) {
    if (/^\d{4}-\d{2}-\d{2}$/.test(d) && d < cutoff) {
      fs.rmSync(path.join(UPLOADS_DIR, d), { recursive: true, force: true });
      removed++;
    }
  }
  return removed;
}

export const IMAGE_TYPES = {
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.heic': 'image/heic',
};
