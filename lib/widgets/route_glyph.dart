import 'package:flutter/material.dart';

import '../theme/palette.dart';

/// A ride in miniature: a dot, the line or lines it runs on, and a ring where
/// it ends. Says "this one is Central, that one changes" without a word.
class RouteGlyph extends StatelessWidget {
  const RouteGlyph({super.key, required this.lines});

  /// The colour of each leg, in travel order. Neighbours of one colour are
  /// drawn as one, because a rider sees one line and not our two halves of it.
  final List<Color> lines;

  static List<Color> merged(Iterable<Color> colors) {
    final out = <Color>[];
    for (final c in colors) {
      if (out.isEmpty || out.last != c) out.add(c);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final legs = merged(lines);
    if (legs.isEmpty) return const SizedBox.shrink();
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size(16 + 30.0 * legs.length, 18),
        painter: _GlyphPainter(legs, context.palette),
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.legs, this.palette);

  final List<Color> legs;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    const y = 9.0;
    for (var i = 0; i < legs.length; i++) {
      canvas.drawLine(
        Offset(8 + 30.0 * i, y),
        Offset(38 + 30.0 * i, y),
        Paint()
          ..color = legs[i]
          ..strokeWidth = 4,
      );
    }
    void ring(double x, Color color, double r, double w) {
      canvas
        ..drawCircle(Offset(x, y), r, Paint()..color = palette.ground)
        ..drawCircle(
          Offset(x, y),
          r,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = w,
        );
    }

    canvas.drawCircle(const Offset(8, y), 5, Paint()..color = legs.first);
    for (var i = 1; i < legs.length; i++) {
      ring(8 + 30.0 * i, palette.text, 4, 2.5);
    }
    ring(8 + 30.0 * legs.length, legs.last, 5.5, 3);
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.palette != palette ||
      old.legs.length != legs.length ||
      [
        for (var i = 0; i < legs.length; i++) old.legs[i] != legs[i],
      ].contains(true);
}
