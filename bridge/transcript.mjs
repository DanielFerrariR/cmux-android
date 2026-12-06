// Claude Code transcripts: lets the phone render a conversation natively, laid
// out for its own width, without resizing the Mac terminal.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const HOME = os.homedir();

// The server answers with `status` as the HTTP status.
const httpError = (status, message) => Object.assign(new Error(message), { status });
export const CLAUDE_SESSIONS_FILE = path.join(HOME, '.cmuxterm', 'claude-hook-sessions.json');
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
export function parseTranscript(text, { sidechain = false } = {}) {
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

/**
 * The conversation in terminal [surfaceUuid]: the tail of its Claude session's
 * transcript, or with [agent] one of its subagents', as chat messages, plus
 * the running subagents. `{ unchanged }` when [since] still matches.
 */
export function read(surfaceUuid, since, agent) {
  const t = transcriptPathFor(surfaceUuid);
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
