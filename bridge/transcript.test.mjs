import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseTranscript } from './transcript.mjs';

const jsonl = (...entries) => entries.map((e) => JSON.stringify(e)).join('\n');
const user = (content, extra = {}) => ({ type: 'user', message: { content }, ...extra });
const assistant = (...content) => ({ type: 'assistant', message: { content } });

test('keeps user and assistant text, skipping meta and broken lines', () => {
  const text = [
    jsonl(user('hello'), user('setup', { isMeta: true })),
    'not json',
    jsonl(assistant({ type: 'text', text: 'hi there' }, { type: 'text', text: '   ' })),
  ].join('\n');
  assert.deepEqual(
    parseTranscript(text).map((m) => [m.role, m.text]),
    [
      ['user', 'hello'],
      ['assistant', 'hi there'],
    ],
  );
});

test('marks failed tool calls and shows a repeated call once', () => {
  const call = { type: 'tool_use', id: 't1', name: 'Bash', input: { command: 'ls' } };
  const msgs = parseTranscript(
    jsonl(
      assistant(call),
      assistant(call), // recorded again after a resume
      user([{ type: 'tool_result', tool_use_id: 't1', is_error: true }]),
    ),
  );
  assert.equal(msgs.length, 1);
  assert.equal(msgs[0].role, 'tool');
  assert.equal(msgs[0].error, true);
});

test('shows a plan and whether it was approved', () => {
  const msgs = parseTranscript(
    jsonl(
      assistant({ type: 'tool_use', id: 'p1', name: 'ExitPlanMode', input: { plan: '1. Do it' } }),
      user([{ type: 'tool_result', tool_use_id: 'p1' }]),
    ),
  );
  assert.deepEqual(
    msgs.map((m) => m.text),
    ['Plan', '1. Do it', 'Plan approved'],
  );
});

test('leaves out subagent entries unless asked for them', () => {
  const text = jsonl({ ...assistant({ type: 'text', text: 'from a subagent' }), isSidechain: true });
  assert.equal(parseTranscript(text).length, 0);
  assert.equal(parseTranscript(text, { sidechain: true }).length, 1);
});
