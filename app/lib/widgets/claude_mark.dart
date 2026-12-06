import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Claude's mark, drawn rather than typed: the ✻ glyph comes from a fallback
/// font that sits it off-center beside text.
class ClaudeMark extends StatelessWidget {
  const ClaudeMark({super.key, this.size = 14});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _ClaudeMarkPainter());
}

class _ClaudeMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final p = Paint()
      ..color = kClaudeOrange
      ..strokeWidth = size.shortestSide * 0.13
      ..strokeCap = StrokeCap.round;
    const rays = 8;
    for (var i = 0; i < rays; i++) {
      final a = i * pi / (rays / 2);
      final d = Offset(cos(a), sin(a));
      canvas.drawLine(c + d * (r * 0.32), c + d * (r * 0.92), p);
    }
  }

  @override
  bool shouldRepaint(_ClaudeMarkPainter old) => false;
}
