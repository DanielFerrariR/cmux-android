// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cmux/models/models.dart';
import 'package:cmux/views/terminal_view.dart';
import 'package:flutter_test/flutter_test.dart';

RenderGrid _grid({List<Map<String, dynamic>> spans = const [], int rows = 4, Map<String, dynamic>? cursor}) =>
    RenderGrid.fromReplay({
      'render_grid': {
        'columns': 20,
        'rows': rows,
        'row_spans': spans,
        'styles': [
          {'id': 0, 'foreground': '#45EB45', 'background': '#0D0D0D', 'background_source': 'default'},
          {'id': 1, 'foreground': '#0D0D0D', 'background': '#45EB45', 'background_source': 'palette', 'inverse': true},
        ],
        'cursor': cursor ?? {'row': 1, 'column': 3, 'visible': true},
      },
    })!;

void main() {
  testWidgets('renders grids with empty rows, styles and the cursor', (tester) async {
    final grid = _grid(spans: [
      {'row': 0, 'column': 2, 'cell_width': 5, 'style_id': 0, 'text': 'hello'},
      {'row': 1, 'column': 0, 'cell_width': 6, 'style_id': 1, 'text': 'world!'},
    ]);
    final rows = buildTerminalRows(grid, TerminalTheme.fallback, 12);
    expect(rows, hasLength(2)); // trailing blank rows below the cursor are trimmed
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: rows))));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('hello', findRichText: true), findsOneWidget);
  });

  testWidgets('renders a completely empty screen', (tester) async {
    final rows = buildTerminalRows(_grid(cursor: {'row': 0, 'column': 0, 'visible': true}), TerminalTheme.fallback, 12);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: rows))));
    expect(tester.takeException(), isNull);
  });
}
