import 'package:flutter/material.dart';

import '../theme/palette.dart';

/// Lets a screen draw its line from the top of the phone without running it
/// through the clock.
///
/// The status bar belongs to the phone: it draws its clock over whatever we
/// put there, and on the 3T the line went straight through the digits (seen on
/// the phone, 30 Dec 2026). So the line fades in just below the bar.
class ClearOfClock extends StatelessWidget {
  const ClearOfClock({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bar = MediaQuery.paddingOf(context).top;
    if (bar == 0) return child;
    final ground = context.palette.ground;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          left: 0,
          top: 0,
          right: 0,
          height: bar + 24,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, bar / (bar + 24), 1],
                  colors: [ground, ground, ground.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
