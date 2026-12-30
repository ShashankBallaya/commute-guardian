import 'package:flutter/material.dart';

/// How large one station's name can be drawn in the room it has.
///
/// "Thane" is five letters and "Chhatrapati Shivaji Maharaj Terminus" is
/// thirty-six, and both have to be the biggest thing on the screen. So the
/// name steps down through a few fixed sizes and only then takes a second or a
/// third line. It never loses letters: this is the stop a sleeping rider is
/// going to.
class StationFit {
  const StationFit._(this.style, this.lines, this.lineHeight, this.height);

  static const _sizes = [1.0, 0.86, 0.72, 0.6, 0.5];

  factory StationFit.of(
    BuildContext context,
    String name, {
    required double width,
    required double largest,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    // From the THEME. Above a Scaffold, DefaultTextStyle is Flutter's own error
    // style, and the wake alert and the arrival screen measure from up there.
    final family = Theme.of(context).textTheme.bodyMedium?.fontFamily;
    TextPainter? painter;
    late TextStyle style;
    for (final step in _sizes) {
      style = TextStyle(
        fontFamily: family,
        fontSize: largest * step,
        height: 1.08,
        letterSpacing: -0.4,
        fontWeight: FontWeight.w600,
      );
      painter?.dispose();
      painter = TextPainter(
        text: TextSpan(text: name, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout(maxWidth: width);
      // One line down to 0.72, then two lines are better than tiny letters.
      // A word broken in the middle is never acceptable, so the longest word
      // has to fit whole.
      final lines = painter.computeLineMetrics().length;
      final wholeWords = painter.minIntrinsicWidth <= width;
      if (wholeWords && lines <= (step > 0.7 ? 1 : 2)) break;
    }
    final metrics = painter!.computeLineMetrics();
    final fit = StationFit._(
      style,
      metrics.isEmpty ? 1 : metrics.length,
      painter.height / (metrics.isEmpty ? 1 : metrics.length),
      painter.height + 1,
    );
    painter.dispose();
    return fit;
  }

  final TextStyle style;
  final int lines;
  final double lineHeight;
  final double height;
}
