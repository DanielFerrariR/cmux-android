/// Paints the terminal grid: one [TerminalRow] per row, made of runs of
/// same-styled cells squeezed or stretched to the cell grid.
library;

import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../theme.dart';

/// Width and height of one terminal cell at `fontSize` in the bundled mono font.
final Map<double, Size> _cellCache = {};
Size measureCell(double fontSize) {
  return _cellCache.putIfAbsent(fontSize, () {
    final tp = TextPainter(
      text: TextSpan(
        text: 'MMMMMMMMMM',
        style: TextStyle(
          fontFamily: kMonoFont,
          fontFamilyFallback: kMonoFallback,
          fontSize: fontSize,
          height: 1.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return Size(tp.width / 10, tp.height);
  });
}

/// A run of text that occupies [cells] terminal cells starting at [column].
class TerminalRun {
  const TerminalRun(this.column, this.cells, this.text, this.style);
  final int column;
  final int cells;
  final String text;
  final TextStyle style;
}

/// One terminal row, painted cell-exact: every run starts at its own column and
/// is squeezed to its cell count, so glyphs drawn from a fallback font
/// (Claude Code's ⏺ ⎿ ⏵ ✻, emoji…) can't push the rest of the row off screen.
class TerminalRow extends StatelessWidget {
  const TerminalRow({super.key, required this.runs, required this.cell});
  final List<TerminalRun> runs;
  final Size cell;

  String get plainText {
    final b = StringBuffer();
    for (final r in runs) {
      while (b.length < r.column) {
        b.write(' ');
      }
      b.write(r.text);
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final cols = runs.isEmpty ? 0 : runs.last.column + runs.last.cells;
    return CustomPaint(
      size: Size(cols * cell.width, cell.height),
      painter: _RowPainter(runs, cell),
    );
  }
}

class _RowPainter extends CustomPainter {
  _RowPainter(this.runs, this.cell);
  final List<TerminalRun> runs;
  final Size cell;

  @override
  void paint(Canvas canvas, Size size) {
    for (final r in runs) {
      final x = r.column * cell.width;
      final w = r.cells * cell.width;
      final bg = r.style.background;
      if (bg != null) {
        canvas.drawRect(Rect.fromLTWH(x, 0, w, cell.height), bg);
      }
      if (r.text.trim().isEmpty) continue;
      final tp = TextPainter(
        text: TextSpan(text: r.text, style: r.style.copyWith()),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final sx = runScale(tp.width, r.cells, cell.width);
      canvas.save();
      canvas.translate(x, (cell.height - tp.height) / 2);
      if (sx != 1) canvas.scale(sx, 1);
      tp.paint(canvas, Offset.zero);
      canvas.restore();
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(_RowPainter old) => old.runs != runs || old.cell != cell;
}

/// Horizontal scale that makes text [painted] px wide fill exactly [cells]
/// cells; 1 when it already does (within half a pixel).
double runScale(double painted, int cells, double cellWidth) {
  final want = cells * cellWidth;
  if (painted <= 0 || (painted - want).abs() < 0.5) return 1;
  return want / painted;
}

/// The runs of every row of [grid] (scrollback first), styled, with the cursor
/// as its own run, and blank rows below the cursor trimmed.
List<List<TerminalRun>> gridRunRows(
  RenderGrid grid,
  TerminalTheme theme,
  double fontSize,
) {
  final defaultFg = grid.foreground ?? theme.foreground;
  final defaultBg = grid.background ?? theme.background;
  final base = TextStyle(
    fontFamily: kMonoFont,
    fontFamilyFallback: kMonoFallback,
    fontSize: fontSize,
    height: 1.2,
    color: defaultFg,
  );

  final out = <List<TerminalRun>>[];
  void addRows(List<GridSpan> spans, int count, {bool withCursor = false}) {
    final byRow = <int, List<GridSpan>>{};
    for (final s in spans) {
      (byRow[s.row] ??= []).add(s);
    }
    for (var r = 0; r < count; r++) {
      final rowSpans = [...?byRow[r]]
        ..sort((a, b) => a.column.compareTo(b.column));
      final runs = <TerminalRun>[];
      final cursor =
          withCursor &&
              grid.cursor != null &&
              grid.cursor!.visible &&
              grid.cursor!.row == r
          ? grid.cursor!.column
          : -1;
      var cursorDrawn = false;
      for (final s in rowSpans) {
        final style = _styleFor(
          grid.styles[s.styleId],
          base,
          defaultFg,
          defaultBg,
        );
        final chars = s.text.characters.toList();
        if (cursor >= s.column &&
            cursor < s.column + s.cellWidth &&
            chars.length == s.cellWidth) {
          // Split the span around the cursor cell.
          final i = cursor - s.column;
          if (i > 0) {
            runs.add(
              TerminalRun(s.column, i, chars.sublist(0, i).join(), style),
            );
          }
          runs.add(
            TerminalRun(cursor, 1, chars[i], _cursorStyle(base, grid, theme)),
          );
          if (i + 1 < chars.length) {
            runs.add(
              TerminalRun(
                cursor + 1,
                chars.length - i - 1,
                chars.sublist(i + 1).join(),
                style,
              ),
            );
          }
          cursorDrawn = true;
        } else {
          runs.add(TerminalRun(s.column, s.cellWidth, s.text, style));
        }
      }
      if (cursor >= 0 && !cursorDrawn) {
        runs.add(TerminalRun(cursor, 1, ' ', _cursorStyle(base, grid, theme)));
        runs.sort((a, b) => a.column.compareTo(b.column));
      }
      out.add(runs);
    }
  }

  if (grid.scrollbackSpans.isNotEmpty) {
    addRows(grid.scrollbackSpans, grid.scrollbackRows);
  }
  addRows(grid.spans, grid.rows, withCursor: true);
  // Trim trailing blank rows below the cursor so short sessions sit at the bottom.
  final lastUsed = max(
    grid.cursor?.row ?? 0,
    grid.spans.fold<int>(
      0,
      (m, s) => s.text.trim().isEmpty ? m : max(m, s.row),
    ),
  );
  final trailing = grid.rows - 1 - lastUsed;
  if (trailing > 0 && out.length > trailing) {
    out.removeRange(out.length - trailing, out.length);
  }
  return out;
}

TextStyle _cursorStyle(TextStyle base, RenderGrid grid, TerminalTheme theme) {
  final t = grid.theme ?? theme;
  return base.copyWith(
    color: t.cursorText,
    background: Paint()..color = t.cursor,
  );
}

TextStyle _styleFor(
  CellStyle? st,
  TextStyle base,
  Color defaultFg,
  Color defaultBg,
) {
  if (st == null) return base;
  var fg = st.foreground ?? defaultFg;
  Color? bg = st.backgroundIsDefault ? null : st.background;
  if (st.inverse) {
    final f = fg;
    fg = st.background ?? defaultBg;
    bg = f;
  }
  if (st.faint) fg = fg.withValues(alpha: 0.6);
  if (st.invisible) fg = Colors.transparent;
  return base.copyWith(
    color: fg,
    background: bg == null ? null : (Paint()..color = bg),
    fontWeight: st.bold ? FontWeight.bold : null,
    fontStyle: st.italic ? FontStyle.italic : null,
    decoration: st.underline
        ? TextDecoration.underline
        : st.strikethrough
        ? TextDecoration.lineThrough
        : null,
    decorationColor: fg,
  );
}
