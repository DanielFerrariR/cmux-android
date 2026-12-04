// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cmux/views/rewrap.dart';
import 'package:cmux/views/terminal_view.dart';
import 'package:flutter_test/flutter_test.dart';

const _s = TextStyle();

List<TerminalRun> _row(String text) => [TerminalRun(0, text.length, text, _s)];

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
}
