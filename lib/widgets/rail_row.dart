import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/palette.dart';

/// What sits on the line beside a row.
enum RailMark {
  /// Nothing: the line only runs past.
  none,

  /// A station.
  stop,

  /// Where the train is.
  now,

  /// The station the rider is going to.
  end,
}

/// One row of a line that runs down a screen, with its words beside it. The
/// wake alert and the arrival are drawn with it, so both read as the end of the
/// same line the rider followed in Travel Mode.
///
/// [centreY] is where the mark sits, measured from the top of the row, so it
/// lines up with the FIRST line of the words however tall they grow.
class RailRow extends StatelessWidget {
  const RailRow({
    super.key,
    required this.child,
    this.mark = RailMark.none,
    this.color,
    this.above,
    this.below,
    this.dashed = false,
    this.centreY = 0,
  });

  final Widget child;
  final RailMark mark;

  /// The mark's colour.
  final Color? color;

  /// The line above and below the mark. Null draws none.
  final Color? above;
  final Color? below;

  /// Breaks the line: a way that was not taken.
  final bool dashed;
  final double centreY;

  static const lineX = 13.0;
  static const textX = 44.0;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _RailPainter(
      mark: mark,
      color: color,
      above: above,
      below: below,
      dashed: dashed,
      centreY: centreY,
      ground: context.palette.ground,
    ),
    child: Padding(
      padding: const EdgeInsets.only(left: textX),
      child: child,
    ),
  );
}

class _RailPainter extends CustomPainter {
  const _RailPainter({
    required this.mark,
    required this.color,
    required this.above,
    required this.below,
    required this.dashed,
    required this.centreY,
    required this.ground,
  });

  final RailMark mark;
  final Color? color;
  final Color? above;
  final Color? below;
  final bool dashed;
  final double centreY;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    void rail(double from, double to, Color color) => canvas.drawLine(
      Offset(RailRow.lineX, from),
      Offset(RailRow.lineX, to),
      Paint()
        ..color = color
        ..strokeWidth = 3,
    );
    void part(double from, double to, Color color) {
      if (!dashed) return rail(from, to, color);
      for (var y = from; y < to; y += 10) {
        rail(y, math.min(y + 5, to), color);
      }
    }

    if (above case final above?) {
      dashed ? part(4, centreY - 12, above) : rail(0, centreY, above);
    }
    if (below case final below?) {
      part(dashed ? centreY + 9 : centreY, size.height, below);
    }
    final color = this.color;
    if (color == null) return;
    final centre = Offset(RailRow.lineX, centreY);
    void ring(double radius, double width) => canvas
      ..drawCircle(centre, radius, Paint()..color = ground)
      ..drawCircle(
        centre,
        radius,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width,
      );
    switch (mark) {
      case RailMark.none:
        break;
      case RailMark.stop:
        ring(5, 2.5);
      case RailMark.now:
        canvas
          ..drawCircle(centre, 11.5, Paint()..color = ground)
          ..drawCircle(centre, 7.5, Paint()..color = color);
      case RailMark.end:
        ring(9, 3.5);
    }
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.mark != mark ||
      old.color != color ||
      old.above != above ||
      old.below != below ||
      old.dashed != dashed ||
      old.centreY != centreY ||
      old.ground != ground;
}
