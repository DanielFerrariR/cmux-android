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
    final prev = lines.isEmpty ? null : lines.last;
    if (prev != null && prev.continuesInto(line, sourceCols)) {
      prev.append(line);
    } else {
      lines.add(line);
    }
  }
  final out = <List<TerminalRun>>[];
  for (final l in lines) {
    out.addAll(l.wrap(cols));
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

const _ruleChars = '─━═-_▔▁┄┈╌';
final _bullet = RegExp(r'^(\s*)([-*•⏺⎿✻●○◦▸▶►]\s+|\d{1,3}[.)]\s+|> )');

class _Line {
  _Line(this.toks);

  final List<_Tok> toks;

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

  bool get isRule {
    final t = text.trim();
    return t.length >= 8 && t.characters.every((c) => _ruleChars.contains(c));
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

  List<List<TerminalRun>> wrap(int cols) {
    final w = width;
    if (w <= cols) return [_runs(toks, 0, w)];
    if (isRule) return [_runs(toks, 0, cols)];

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
