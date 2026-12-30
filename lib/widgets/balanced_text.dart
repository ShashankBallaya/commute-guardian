import 'package:flutter/material.dart';

/// A headline whose lines come out about the same length, so it never leaves
/// one short word alone on its last line.
///
/// Measured against the width of the phone less [margins], because headlines
/// here sit inside [FillOrScroll], whose intrinsic pass a LayoutBuilder cannot
/// answer.
class BalancedText extends StatelessWidget {
  const BalancedText(
    this.text, {
    super.key,
    required this.style,
    this.margins = 44,
  });

  final String text;
  final TextStyle style;
  final double margins;

  @override
  Widget build(BuildContext context) {
    final full = MediaQuery.sizeOf(context).width - margins;
    final merged = DefaultTextStyle.of(context).style.merge(style);
    final painter = TextPainter(
      text: TextSpan(text: text, style: merged),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: full);
    final lines = painter.computeLineMetrics().length;
    var best = full;
    if (lines > 1) {
      var low = full / 2, high = full;
      while (high - low > 2) {
        final mid = (low + high) / 2;
        painter.layout(maxWidth: mid);
        final fits =
            painter.computeLineMetrics().length <= lines &&
            painter.minIntrinsicWidth <= mid;
        if (fits) {
          high = mid;
        } else {
          low = mid;
        }
      }
      best = high + 1;
    }
    painter.dispose();
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: best),
        child: Text(text, style: style),
      ),
    );
  }
}
