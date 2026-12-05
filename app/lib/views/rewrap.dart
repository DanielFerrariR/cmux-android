import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'terminal_view.dart' show TerminalRun;

/// Re-wraps terminal rows laid out for a wide (Mac) terminal to [cols] columns
/// on the phone, without resizing the terminal itself.
///
/// - Rows that fit are kept as they are.
/// - Rule lines (`────`, `━━━`, `═══`) are cut to the width.
/// - Paragraphs the program already wrapped at the Mac width are joined back
///   together, then wrapped at word boundaries, with a hanging indent under
///   bullets ("- ", "1. ", "⏺ ", "⎿ ").
List<List<TerminalRun>> rewrapRows(
  List<List<TerminalRun>> rows, {
  required int sourceCols,
  required int cols,
}) {
  if (cols <= 0) return rows;
  final lines = <_Line>[];
  for (final r in rows) {
    final line = _Line.fromRuns(r);
    // Claude Code draws "Jump to bottom" over whatever conversation row is
    // there; put it on a row of its own, centered at the phone width.
    final hint = line.splitHint();
    if (hint != null) {
      for (final part in [hint.before, hint.after]) {
        if (!part.isBlank) lines.add(part);
      }
      lines.add(hint.hint..centered = true);
      continue;
    }
    final prev = lines.isEmpty ? null : lines.last;
    if (prev != null && prev.centered) {
      lines.add(line);
      continue;
    }
    if (prev != null && prev.continuesInto(line, sourceCols)) {
      prev.append(line);
    } else {
      lines.add(line);
    }
  }
  final out = <List<TerminalRun>>[];
  for (final l in lines) {
    out.addAll(l.wrap(cols, sourceCols));
  }
  return out;
}

class _Tok {
  _Tok(this.text, this.cells, this.style);
  final String text;
  final int cells;
  final TextStyle style;
  bool get isSpace => text.trim().isEmpty;
}

/// Claude Code's scroll hint: "Jump to bottom (click) ↓", or
/// "1 new message (click) ↓" once more has arrived below.
final jumpHint = RegExp(
  r'(?:Jump to bottom|\d+ new messages?)[^\n↓]*?\(click\)\s*↓?',
);

const _ruleChars = '─━═-_▔▁┄┈╌';
final _bullet = RegExp(r'^(\s*)([-*•⏺⎿✻●○◦▸▶►]\s+|\d{1,3}[.)]\s+|> )');

class _Line {
  _Line(this.toks);

  final List<_Tok> toks;

  /// Shown centered on its own row (the Mac's "Jump to bottom" hint).
  bool centered = false;

  /// Claude Code's scroll hint in this row. It is drawn with a background,
  /// which tells it apart from conversation text quoting the same words.
  RegExpMatch? get hintMatch {
    final t = text;
    for (final m in jumpHint.allMatches(t)) {
      var pos = 0;
      for (final tok in toks) {
        if (pos >= m.start) {
          if (tok.style.background != null) return m;
          break;
        }
        pos += tok.text.length;
      }
    }
    return null;
  }

  /// Splits Claude Code's scroll hint out of this row, if it has one.
  ({_Line before, _Line hint, _Line after})? splitHint() {
    final m = hintMatch;
    if (m == null) return null;
    // Map character offsets to tokens (wide glyphs are one token).
    final starts = <int>[];
    var pos = 0;
    for (final t in toks) {
      starts.add(pos);
      pos += t.text.length;
    }
    int tokAt(int offset) {
      for (var i = 0; i < starts.length; i++) {
        if (starts[i] >= offset) return i;
      }
      return toks.length;
    }

    final a = tokAt(m.start), b = tokAt(m.end);
    return (
      before: _Line(toks.sublist(0, a)),
      hint: _Line(toks.sublist(a, b)),
      after: _Line([
        for (var i = 0; i < a; i++) _Tok(' ', 1, const TextStyle()),
        ...toks.sublist(b),
      ]),
    );
  }

  factory _Line.fromRuns(List<TerminalRun> runs) {
    final toks = <_Tok>[];
    var col = 0;
    for (final r in runs) {
      if (r.column > col) {
        toks.add(
          _Tok(' ' * (r.column - col), r.column - col, const TextStyle()),
        );
      }
      final chars = r.text.characters.toList();
      if (chars.length == r.cells) {
        for (final c in chars) {
          toks.add(_Tok(c, 1, r.style));
        }
      } else {
        // Wide glyphs: keep the run whole.
        toks.add(_Tok(r.text, r.cells, r.style));
      }
      col = r.column + r.cells;
    }
    // Split padding tokens into single cells so wrapping can break anywhere.
    final flat = <_Tok>[];
    for (final t in toks) {
      if (t.isSpace && t.cells > 1 && t.text.length == t.cells) {
        for (var i = 0; i < t.cells; i++) {
          flat.add(_Tok(' ', 1, t.style));
        }
      } else {
        flat.add(t);
      }
    }
    return _Line(flat);
  }

  String get text => toks.map((t) => t.text).join();

  /// Visible width, ignoring trailing blanks (but keeping a styled cursor).
  int get width {
    var w = 0, end = 0;
    for (final t in toks) {
      w += t.cells;
      if (!t.isSpace || t.style.background != null) end = w;
    }
    return end;
  }

  int get indent {
    var n = 0;
    for (final t in toks) {
      if (t.text != ' ') break;
      n++;
    }
    return n;
  }

  bool get isBlank => width == 0;

  /// Indent for continuation lines: under the text after a bullet, if any.
  int get hang {
    final m = _bullet.firstMatch(text);
    return m == null ? indent : m.group(0)!.characters.length;
  }

  /// A horizontal rule, possibly with a title in it ("──── name ─").
  bool get isRule {
    final t = text.trim();
    if (t.length < 8 || !_ruleChars.contains(t.characters.first)) return false;
    final ruled = t.characters.where((c) => _ruleChars.contains(c)).length;
    return ruled >= t.characters.length * 0.6;
  }

  /// Whether [next] is the continuation of this paragraph that the program
  /// wrapped at the Mac width ([sourceCols]).
  bool continuesInto(_Line next, int sourceCols) {
    if (isBlank || next.isBlank || isRule || next.isRule) return false;
    if (width < sourceCols - 24) return false; // this row wasn't full
    if (_bullet.hasMatch(next.text)) return false; // a new list item
    return next.indent == hang;
  }

  void append(_Line next) {
    // Drop trailing blanks, add one space, then the next row without its indent.
    while (toks.isNotEmpty &&
        toks.last.isSpace &&
        toks.last.style.background == null) {
      toks.removeLast();
    }
    final style = toks.isEmpty ? const TextStyle() : toks.last.style;
    toks.add(_Tok(' ', 1, style));
    toks.addAll(next.toks.skip(next.indent));
  }

  /// The tokens after the first [n] cells (the indent is all blanks).
  List<_Tok> _afterCells(int n) {
    var used = 0;
    final out = <_Tok>[];
    for (final t in toks) {
      if (used >= n) {
        out.add(t);
      } else if (used + t.cells > n) {
        final keep = used + t.cells - n;
        out.add(_Tok(' ' * keep, keep, t.style));
      }
      used += t.cells;
    }
    return out;
  }

  List<List<TerminalRun>> wrap(int cols, [int? sourceCols]) {
    final w = width;
    final ind = indent;
    if (centered) {
      final body = _afterCells(ind);
      final bw = w - ind;
      if (bw >= cols) return [_runs(body, 0, cols)];
      final pad = (cols - bw) ~/ 2;
      return [
        _runs(
          [
            for (var i = 0; i < pad; i++) _Tok(' ', 1, const TextStyle()),
            ...body,
          ],
          0,
          pad + bw,
        ),
      ];
    }
    // Centered text (e.g. Claude Code's "Jump to bottom"): center it again.
    // Checked before the fits-as-is case, which would leave it off-center.
    if (sourceCols != null &&
        ind > 0 &&
        w - ind < cols &&
        (ind - (sourceCols - w)).abs() <= 2) {
      final pad = (cols - (w - ind)) ~/ 2;
      return [
        _runs(
          [
            for (var i = 0; i < pad; i++) _Tok(' ', 1, const TextStyle()),
            ..._afterCells(ind),
          ],
          0,
          pad + w - ind,
        ),
      ];
    }
    if (w <= cols) return [_runs(toks, 0, w)];
    if (isRule) return [_runs(toks, 0, cols)];
    // Right-aligned text (e.g. "5% until auto-compact"): keep it right-aligned.
    if (ind > 0 && w - ind <= cols && ind >= cols ~/ 2) {
      final shift = ind - (cols - (w - ind));
      return [_runs(toks.sublist(shift), 0, cols)];
    }

    final hangCells = min(hang, cols ~/ 2);
    final out = <List<TerminalRun>>[];
    var line = <_Tok>[];
    var lineW = 0;
    var first = true;

    void flush() {
      out.add(_runs(line, 0, cols));
      line = [
        for (var i = 0; i < hangCells; i++) _Tok(' ', 1, const TextStyle()),
      ];
      lineW = hangCells;
      first = false;
    }

    // Only up to the visible width; trailing blanks would make empty lines.
    var used = 0;
    final visible = <_Tok>[];
    for (final t in toks) {
      if (used >= w) break;
      visible.add(t);
      used += t.cells;
    }

    for (var i = 0; i < visible.length; i++) {
      final t = visible[i];
      if (!first &&
          lineW == hangCells &&
          t.isSpace &&
          t.style.background == null) {
        continue; // no leading blanks on continuation lines
      }
      if (lineW + t.cells > cols) {
        // Break at the last blank of this line if there is one.
        var cut = -1;
        for (var j = line.length - 1; j > hangCells; j--) {
          if (line[j].isSpace) {
            cut = j;
            break;
          }
        }
        if (cut > 0 && !t.isSpace) {
          final carry = line.sublist(cut + 1);
          line = line.sublist(0, cut);
          flush();
          line.addAll(carry);
          lineW += carry.fold<int>(0, (a, c) => a + c.cells);
        } else {
          flush();
          if (t.isSpace) continue;
        }
      }
      line.add(t);
      lineW += t.cells;
    }
    if (line.isNotEmpty && lineW > hangCells) out.add(_runs(line, 0, cols));
    return out;
  }

  /// Packs tokens into runs (consecutive tokens with the same style).
  static List<TerminalRun> _runs(List<_Tok> toks, int start, int maxCells) {
    final out = <TerminalRun>[];
    var col = 0;
    final buf = StringBuffer();
    var cells = 0;
    TextStyle? style;
    var runCol = 0;
    void push() {
      if (cells > 0 && style != null) {
        out.add(TerminalRun(runCol, cells, buf.toString(), style));
      }
      buf.clear();
      cells = 0;
    }

    for (final t in toks) {
      if (col + t.cells > maxCells) break;
      if (!identical(t.style, style) && t.style != style) {
        push();
        style = t.style;
        runCol = col;
      }
      buf.write(t.text);
      cells += t.cells;
      col += t.cells;
    }
    push();
    return out;
  }
}

/// Where a dialog Claude Code is showing starts (a question, a permission or
/// plan prompt), or null if it shows none: the bottom of its screen then has a
/// ❯ menu cursor rather than the ❯ input box. The dialog starts after the
/// last rule line above the cursor.
int? claudeDialogStart(List<List<TerminalRun>> rows) {
  final lines = [for (final r in rows) _Line.fromRuns(r)];
  var end = lines.length - 1;
  while (end >= 0 && lines[end].isBlank) {
    end--;
  }
  var cursor = -1;
  for (var i = end; i >= 0; i--) {
    if (lines[i].text.trimLeft().startsWith('❯')) {
      cursor = i;
      break;
    }
  }
  if (cursor < 1 || lines[cursor - 1].isRule) return null; // the input box
  for (var i = cursor - 1; i >= 0; i--) {
    if (lines[i].isRule) return i + 1;
  }
  return 0;
}

/// [rows] without Claude Code's ❯ input box: the phone has its own input
/// field. For a Claude tab shown as a plain screen (no conversation yet).
List<List<TerminalRun>> withoutClaudeInputBox(List<List<TerminalRun>> rows) {
  final box = claudeInputBox(rows);
  if (box == null) return rows;
  return [...rows.sublist(0, box.top), ...rows.sublist(box.bottom + 1)];
}

/// Rows [top]..[bottom] of Claude Code's ❯ input box, rules included: the
/// last ❯ line, from the rule above it to the rule under the input.
({int top, int bottom})? claudeInputBox(List<List<TerminalRun>> rows) {
  final lines = [for (final r in rows) _Line.fromRuns(r)];
  var end = lines.length - 1;
  while (end >= 0 && lines[end].isBlank) {
    end--;
  }
  var prompt = -1;
  for (var i = end; i >= 0; i--) {
    if (lines[i].text.trimLeft().startsWith('❯')) {
      prompt = i;
      break;
    }
  }
  // Claude's input box has its top rule right above the ❯ line. A ❯ with
  // anything else above it is the cursor of a menu (a question, a
  // permission prompt), which must stay visible.
  if (prompt < 1 || !lines[prompt - 1].isRule) return null;
  var top = prompt;
  for (var i = prompt - 1; i >= 0 && i >= prompt - 30; i--) {
    if (lines[i].isRule) {
      top = i;
      break;
    }
  }
  var bottom = prompt;
  for (var i = prompt + 1; i <= end; i++) {
    if (lines[i].isRule) {
      bottom = i;
      break;
    }
  }
  return (top: top, bottom: bottom);
}

/// The live bottom block of a Claude Code screen: the spinner or "done" line
/// and notes like "5% until auto-compact" above the ❯ input box, and the
/// status lines under it. The input box itself is left out (the phone has its
/// own input field). Empty if the screen has no input box.
List<List<TerminalRun>> claudeLiveBlock(List<List<TerminalRun>> screenRows) {
  final p = claudeLiveParts(screenRows);
  return [...p.notes, ...p.status];
}

/// [claudeLiveBlock] in its two parts: [notes] above the input box and
/// [status] under it. [macScrolled] is set when Claude Code on the Mac is
/// scrolled up ("Jump to bottom"): the rows above the box are then old
/// conversation, not the live spinner, so [notes] is left empty.
({
  List<List<TerminalRun>> notes,
  List<List<TerminalRun>> status,
  bool macScrolled,
})
claudeLiveParts(List<List<TerminalRun>> screenRows) {
  const none = (
    notes: <List<TerminalRun>>[],
    status: <List<TerminalRun>>[],
    macScrolled: false,
  );
  final text = [for (final r in screenRows) _Line.fromRuns(r).text];
  final lines = [for (final r in screenRows) _Line.fromRuns(r)];
  var end = text.length - 1;
  while (end >= 0 && lines[end].isBlank) {
    end--;
  }
  var prompt = -1;
  for (var i = end; i >= 0; i--) {
    if (text[i].trimLeft().startsWith('❯')) {
      prompt = i;
      break;
    }
  }
  if (prompt < 1 || !lines[prompt - 1].isRule) return none; // a menu
  bool isJumpHint(int k) => lines[k].hintMatch != null;
  var macScrolled = false;
  for (var k = 0; k < text.length; k++) {
    if (isJumpHint(k)) macScrolled = true;
  }
  var start = prompt;
  for (var i = prompt - 1; i >= 0 && i >= prompt - 30; i--) {
    if (lines[i].isRule) {
      start = i;
      break;
    }
  }
  // The box: from its top rule to the rule under the (possibly multi-line)
  // input.
  final boxTop = start;
  var boxBottom = prompt;
  for (var i = prompt + 1; i <= end; i++) {
    if (lines[i].isRule) {
      boxBottom = i;
      break;
    }
  }
  // Notes right above the input box: the spinner / "done" line and
  // right-aligned hints, possibly with blank rows in between.
  const spinner = '✻✳✢✶✽·*⏺●';
  var i = start - 1;
  var taken = 0;
  while (i >= 0 && taken < 4) {
    if (lines[i].isBlank) {
      i--;
      continue;
    }
    final t = text[i].trimLeft();
    // "Jump to bottom" is about the Mac's scroll position; the phone
    // scrolls on its own, so it isn't part of the live block.
    if (isJumpHint(i)) {
      i--;
      continue;
    }
    final rightAligned = lines[i].indent > 20;
    final isSpinner = t.isNotEmpty && spinner.contains(t.characters.first);
    // "⎿ Tip: …" under the spinner.
    final isNote = t.startsWith('⎿') && lines[i].indent <= 4;
    if (!rightAligned && !isSpinner && !isNote) break;
    start = i;
    taken++;
    i--;
    if (isSpinner) break; // the spinner line is the top of the block
  }
  final notes = <List<TerminalRun>>[];
  final status = <List<TerminalRun>>[];
  var blank = false;
  for (var k = start; k <= end; k++) {
    if (k >= boxTop && k <= boxBottom) continue;
    if (isJumpHint(k)) continue;
    if (lines[k].isBlank) {
      if (blank) continue; // collapse runs of blank rows
      blank = true;
    } else {
      blank = false;
    }
    if (k < boxTop) {
      if (!macScrolled) notes.add(screenRows[k]);
    } else {
      status.add(screenRows[k]);
    }
  }
  return (notes: notes, status: status, macScrolled: macScrolled);
}
