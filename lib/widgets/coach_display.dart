import 'package:flutter/material.dart';

import '../theme/palette.dart';
import '../theme/type_scale.dart';
import 'swap.dart';

/// The "next station" display of a Mumbai local, in the app's own calm.
///
/// IT NEVER CHANGES HEIGHT. The name changes every few minutes, and a panel
/// that grew for a long one would push the rider's place down the screen.
class CoachDisplay extends StatelessWidget {
  const CoachDisplay({
    super.key,
    required this.name,
    required this.nameMr,
    required this.color,
    this.minutes,
    this.arrived = false,
    this.compact = false,
  });

  final String name;
  final String nameMr;
  final Color color;

  /// Minutes to [name], or null when there is nothing honest to say.
  final int? minutes;

  /// The ride is over and [name] is where the rider is.
  final bool arrived;

  /// One line instead of two, for a phone with no room.
  final bool compact;

  static const _nameSize = 28.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Already the biggest words on the screen, so they grow only a little.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Builder(
        builder: (context) {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          final minutes = this.minutes;
          return Semantics(
            container: true,
            excludeSemantics: true,
            label: arrived
                ? 'You have arrived at $name'
                : minutes == null
                ? 'Next station $name'
                : 'Next station $name, in about $minutes min',
            child: Container(
              padding: EdgeInsets.fromLTRB(16, compact ? 8 : 10, 16, 10),
              decoration: BoxDecoration(
                color: palette.well,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!compact) ...[
                    SizedBox(
                      height: 21 * scale,
                      child: _OneLine(
                        arrived
                            ? 'तुमचे स्टेशन  ·  Your stop'
                            : 'पुढील स्टेशन  ·  Next station',
                        style: TextStyle(
                          fontSize: TypeScale.small,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: palette.textSoft,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                  SizedBox(
                    height: 38 * scale,
                    child: Row(
                      children: [
                        // Clipped, so the name rises INTO the display rather
                        // than across its edge.
                        Expanded(
                          child: ClipRect(
                            child: Swap(
                              rise: 0.6,
                              alignment: Alignment.centerLeft,
                              child: _Name(
                                name,
                                nameMr,
                                color: color,
                                key: ValueKey(name),
                              ),
                            ),
                          ),
                        ),
                        Swap(
                          rise: 0.35,
                          alignment: Alignment.centerRight,
                          child: minutes == null || arrived
                              ? const SizedBox(key: ValueKey('none'))
                              : Padding(
                                  key: ValueKey(minutes),
                                  padding: const EdgeInsets.only(left: 12),
                                  child: Text(
                                    '$minutes min',
                                    style: TextStyle(
                                      fontSize: TypeScale.row,
                                      height: 1.2,
                                      fontWeight: FontWeight.w700,
                                      color: palette.text,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Both names when both can be read, the English one alone when they cannot.
/// Chhatrapati Shivaji Maharaj Terminus takes two lines.
class _Name extends StatelessWidget {
  const _Name(this.name, this.nameMr, {required this.color, super.key});

  final String name;
  final String nameMr;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: CoachDisplay._nameSize,
      height: 1.15,
      letterSpacing: -0.4,
      fontWeight: FontWeight.w700,
      color: color,
    );
    final both = TextSpan(
      text: name,
      style: style,
      children: [
        TextSpan(
          text: '   $nameMr',
          style: style.copyWith(
            fontSize: 21,
            letterSpacing: 0,
            fontWeight: FontWeight.w600,
            color: context.palette.text,
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        double width(InlineSpan span) => lineWidth(context, span);
        final InlineSpan span;
        if (width(both) * 0.8 <= box.maxWidth) {
          span = both;
        } else {
          span = TextSpan(text: name, style: style);
          if (width(span) * 0.66 > box.maxWidth) {
            return Align(
              alignment: Alignment.centerLeft,
              child: Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: style.copyWith(fontSize: 16.5, height: 1.1),
              ),
            );
          }
        }
        return Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(span, maxLines: 1, softWrap: false),
          ),
        );
      },
    );
  }
}

class _OneLine extends StatelessWidget {
  const _OneLine(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(text, maxLines: 1, softWrap: false, style: style),
    ),
  );
}

/// How wide [span] is on one line, in the app's own font.
double lineWidth(BuildContext context, InlineSpan span) {
  final painter = TextPainter(
    text: TextSpan(
      style: TextStyle(
        fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
      ),
      children: [span],
    ),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}
