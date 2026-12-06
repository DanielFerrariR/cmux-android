// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shannon/models/models.dart';
import 'package:shannon/views/terminal_view.dart';

/// One [TerminalRow] per terminal row, built the way the terminal view does.
List<Widget> buildTerminalRows(
  RenderGrid grid,
  TerminalTheme theme,
  double fontSize,
) {
  final cell = measureCell(fontSize);
  return [
    for (final runs in gridRunRows(grid, theme, fontSize))
      TerminalRow(runs: runs, cell: cell),
  ];
}

RenderGrid _grid({
  List<Map<String, dynamic>> spans = const [],
  int rows = 4,
  Map<String, dynamic>? cursor,
}) => RenderGrid.fromReplay({
  'render_grid': {
    'columns': 20,
    'rows': rows,
    'row_spans': spans,
    'styles': [
      {
        'id': 0,
        'foreground': '#45EB45',
        'background': '#0D0D0D',
        'background_source': 'default',
      },
      {
        'id': 1,
        'foreground': '#0D0D0D',
        'background': '#45EB45',
        'background_source': 'palette',
        'inverse': true,
      },
    ],
    'cursor': cursor ?? {'row': 1, 'column': 3, 'visible': true},
  },
})!;

void main() {
  testWidgets('renders grids with empty rows, styles and the cursor', (
    tester,
  ) async {
    final grid = _grid(
      spans: [
        {
          'row': 0,
          'column': 2,
          'cell_width': 5,
          'style_id': 0,
          'text': 'hello',
        },
        {
          'row': 1,
          'column': 0,
          'cell_width': 6,
          'style_id': 1,
          'text': 'world!',
        },
      ],
    );
    final rows = buildTerminalRows(grid, TerminalTheme.fallback, 12);
    expect(
      rows,
      hasLength(2),
    ); // trailing blank rows below the cursor are trimmed
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Column(children: rows)),
      ),
    );
    expect(tester.takeException(), isNull);
    final painted = tester
        .widgetList<TerminalRow>(find.byType(TerminalRow))
        .toList();
    expect(painted.first.plainText, '  hello');
    expect(painted[1].plainText, 'world!');
  });

  testWidgets(
    'rows are exactly columns x cell wide, even with glyphs the font lacks',
    (tester) async {
      final grid = _grid(
        spans: [
          {'row': 0, 'column': 0, 'cell_width': 2, 'style_id': 0, 'text': '⏺ '},
          {
            'row': 0,
            'column': 2,
            'cell_width': 18,
            'style_id': 0,
            'text': 'abcdefghijklmnopqr',
          },
        ],
        cursor: {'row': 0, 'column': 19, 'visible': true},
      );
      final rows = buildTerminalRows(grid, TerminalTheme.fallback, 12);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: rows,
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final cell = measureCell(12);
      expect(
        tester.getSize(find.byType(TerminalRow).first).width,
        closeTo(20 * cell.width, 0.01),
      );
    },
  );

  test('runScale squeezes or stretches runs to their cell count', () {
    expect(runScale(70, 10, 7), 1); // already exact
    expect(runScale(70.3, 10, 7), 1); // within half a pixel
    expect(runScale(84, 10, 7), closeTo(70 / 84, 1e-9)); // wide fallback glyph
    expect(runScale(0, 3, 7), 1); // nothing painted
  });

  testWidgets('renders a completely empty screen', (tester) async {
    final rows = buildTerminalRows(
      _grid(cursor: {'row': 0, 'column': 0, 'visible': true}),
      TerminalTheme.fallback,
      12,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Column(children: rows)),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
