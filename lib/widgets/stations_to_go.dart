import 'package:flutter/material.dart';

import '../theme/palette.dart';
import '../theme/type_scale.dart';
import 'swap.dart';

/// How many are left, in one quiet line. The display under it is the loud one.
class StationsToGo extends StatelessWidget {
  const StationsToGo({
    super.key,
    required this.stationsRemaining,
    required this.color,
    this.corner,
  });

  final int stationsRemaining;
  final Color color;
  final Widget? corner;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.4,
      child: Row(
        children: [
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // It rises as it fades: the count changing IS the news, once
                  // every few minutes.
                  Swap(
                    rise: 0.35,
                    alignment: Alignment.centerRight,
                    child: Text(
                      '$stationsRemaining',
                      key: ValueKey(stationsRemaining),
                      style: TextStyle(
                        fontSize: 32,
                        height: 1.1,
                        letterSpacing: -0.4,
                        fontWeight: FontWeight.w700,
                        color: color,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Padding(
                      // Down onto the number's own baseline.
                      padding: const EdgeInsets.only(top: 6),
                      // "to go", not "to". The owner read "1 station to
                      // Ambivli" as one station BEFORE Ambivli, on a screen he
                      // wrote himself.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          stationsRemaining == 1
                              ? 'station to go'
                              : 'stations to go',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: TypeScale.stop,
                            height: 1.15,
                            fontWeight: FontWeight.w600,
                            color: palette.textSoft,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Its picture sits in the middle of a 48 dp target, so it is pulled
          // out to line up with the edge of everything under it.
          if (corner case final corner?)
            Transform.translate(offset: const Offset(11, 0), child: corner),
        ],
      ),
    );
  }
}
