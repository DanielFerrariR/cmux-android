import 'package:flutter/rendering.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shannon/widgets/legacy_material_bridge.dart';

// flutter_markdown_plus still reads Flutter's deprecated Material library;
// these guard the bridge that feeds it our material_ui theme.
void main() {
  final theme = ThemeData(
    brightness: Brightness.dark,
    iconTheme: const IconThemeData(color: Color(0xFF00FF00)),
  );

  Widget app(Widget child) => MaterialApp(
    theme: theme,
    builder: (context, c) => LegacyMaterialBridge(child: c!),
    home: Scaffold(body: child),
  );

  testWidgets('selectable Markdown renders with our style sheet', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        MarkdownBody(
          data: 'Hello **world**',
          selectable: true,
          styleSheet: MarkdownStyleSheet(
            p: const TextStyle(color: Color(0xFFFF0000)),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    // The package's SelectableText is the old library's class, so look at
    // the EditableText (shared widgets layer) it builds.
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.controller.text, 'Hello world');
    final span = tester.allRenderObjects
        .whereType<RenderEditable>()
        .single
        .text!;
    final colors = <Color?>[];
    span.visitChildren((s) {
      colors.add(s.style?.color);
      return true;
    });
    expect(colors, contains(const Color(0xFFFF0000)));
  });

  testWidgets('keeps our icon theme below the bridge', (tester) async {
    late Color? color;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) {
            color = IconTheme.of(context).color;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(color, const Color(0xFF00FF00));
  });
}
