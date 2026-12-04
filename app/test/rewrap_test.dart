// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cmux/views/rewrap.dart';
import 'package:cmux/views/terminal_view.dart';
import 'package:flutter_test/flutter_test.dart';

const _s = TextStyle();

List<TerminalRun> _row(String text) {
  // Claude Code's scroll hint is drawn with a background.
  final m = jumpHint.firstMatch(text);
  if (m == null) return [TerminalRun(0, text.length, text, _s)];
  final hint = TextStyle(background: Paint()..color = Colors.grey);
  return [
    if (m.start > 0) TerminalRun(0, m.start, text.substring(0, m.start), _s),
    TerminalRun(m.start, m.end - m.start, m.group(0)!, hint),
    if (m.end < text.length)
      TerminalRun(m.end, text.length - m.end, text.substring(m.end), _s),
  ];
}

List<TerminalRun> _plainRow(String text) => [
  TerminalRun(0, text.length, text, _s),
];

String _plain(List<TerminalRun> runs) =>
    TerminalRow(runs: runs, cell: const Size(1, 1)).plainText;

List<String> _wrap(List<String> rows, {int source = 40, int cols = 20}) =>
    rewrapRows(
      [for (final r in rows) _row(r)],
      sourceCols: source,
      cols: cols,
    ).map(_plain).toList();

void main() {
  test('keeps rows that already fit', () {
    expect(_wrap(['short line', '', 'another']), ['short line', '', 'another']);
  });

  test('wraps long rows at word boundaries', () {
    final out = _wrap(['alpha beta gamma delta epsilon zeta']);
    expect(out, ['alpha beta gamma', 'delta epsilon zeta']);
    expect(out.every((l) => l.length <= 20), isTrue);
  });

  test('joins a paragraph the program wrapped at the Mac width', () {
    // Row 1 fills the 40-column source width, so row 2 continues it.
    final out = _wrap(['one two three four five six seven eight', 'nine ten']);
    expect(out.join(' '), 'one two three four five six seven eight nine ten');
    expect(out.every((l) => l.length <= 20), isTrue);
  });

  test('does not join a short row with the next one', () {
    expect(_wrap(['done.', 'next line']), ['done.', 'next line']);
  });

  test('hangs continuation lines under a bullet', () {
    final out = _wrap(['- alpha beta gamma delta epsilon']);
    expect(out.first.startsWith('- '), isTrue);
    expect(
      out.skip(1).every((l) => l.startsWith('  ') && !l.startsWith('   ')),
      isTrue,
    );
  });

  test('cuts rule lines to the width', () {
    expect(_wrap(['─' * 40]), ['─' * 20]);
  });

  test('hard-breaks a word longer than the width', () {
    final out = _wrap(['x' * 45], source: 60);
    expect(out, ['x' * 20, 'x' * 20, 'x' * 5]);
  });

  test('cuts rules with a title in them', () {
    final out = _wrap(['${'─' * 30} name ─']);
    expect(out, ['─' * 20]);
  });

  test('keeps right-aligned text right-aligned', () {
    final out = _wrap(['${' ' * 30}5% left']);
    expect(out, ['${' ' * 13}5% left']);
  });

  test('re-centers centered text', () {
    // "Jump to bottom" centered on a 40-column row.
    final out = _wrap(['${' ' * 13}Jump to bottom${' ' * 13}']);
    expect(out, ['   Jump to bottom']);
  });

  test('centers the Jump to bottom hint even over text', () {
    // Drawn over a conversation row, off-center, with a message count.
    final out = _wrap(
      ['some text  Jump to bottom · 1 new message (click) ↓'],
      source: 60,
      cols: 50,
    );
    expect(out, ['some text', '     Jump to bottom · 1 new message (click) ↓']);
  });

  test('conversation quoting the hint is not the hint', () {
    final rule = '─' * 30;
    final rows = [
      _plainRow('it reads "1 new message (click) ↓" now'),
      _plainRow('✻ Working… (56s)'),
      _plainRow('$rule name ─'),
      _plainRow('❯ '),
      _plainRow(rule),
    ];
    final p = claudeLiveParts(rows);
    expect(p.macScrolled, isFalse);
    expect(p.notes.map(_plain), ['✻ Working… (56s)']);
  });

  test('finds the live block of a Claude Code screen', () {
    List<String> block(List<String> rows) =>
        claudeLiveBlock([for (final r in rows) _row(r)]).map(_plain).toList();
    final rule = '─' * 30;
    expect(
      block([
        '⏺ Earlier answer text',
        '',
        '· Finagling… (23s)',
        '${' ' * 25}5% left',
        '$rule name ─',
        '❯ my draft',
        rule,
        '  ⏵⏵ auto mode on',
        '',
        '',
      ]),
      ['· Finagling… (23s)', '${' ' * 25}5% left', '  ⏵⏵ auto mode on'],
    );
    expect(block(['just a shell \$ ']), isEmpty);
    // Scrolled up on the Mac: the rows above the box are old conversation.
    final scrolled = claudeLiveParts([
      for (final r in [
        '⏺ An old answer',
        '${' ' * 13}Jump to bottom (click) ↓',
        '$rule name ─',
        '❯ ',
        rule,
        '  ⏵⏵ auto mode on',
      ])
        _row(r),
    ]);
    expect(scrolled.macScrolled, isTrue);
    // The variant with a count of new messages, under the spinner line.
    expect(
      block([
        '✻ Cooked for 1m 8s',
        '1 new message (click) ↓',
        '$rule name ─',
        '❯ ',
        rule,
        '  ⏵⏵ auto mode on',
      ]),
      ['  ⏵⏵ auto mode on'],
    );
    expect(scrolled.notes, isEmpty);
    expect(scrolled.status.map(_plain), ['  ⏵⏵ auto mode on']);
    expect(
      block([
        'old',
        '✽ Finagling… (2m)',
        '  ⎿  Tip: use /btw',
        '',
        rule,
        '❯ ',
        rule,
      ]),
      ['✽ Finagling… (2m)', '  ⎿  Tip: use /btw', ''],
    );
  });
}
