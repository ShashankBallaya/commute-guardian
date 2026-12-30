import 'package:flutter/material.dart';

import '../theme/motion.dart';

/// Crossfades between two states of one place on the screen.
///
/// `AnimatedSwitcher` with the two things it leaves to the caller: the old
/// child leaves faster than the new one arrives, and THE OLD CHILD STOPS
/// TAKING TAPS. Without the second, a button on its way out can still be
/// pressed, and a double tap acts twice.
///
/// The child needs a key that differs between the two states.
class Swap extends StatelessWidget {
  const Swap({
    super.key,
    required this.child,
    this.rise = 0,
    this.alignment = Alignment.center,
  });

  final Widget child;

  /// How far the new child travels up as it arrives, as a share of its own
  /// height. Dropped under reduced motion.
  final double rise;

  final Alignment alignment;

  /// The SAME wrapper in both roles, carrying the child's own key. Wrapping
  /// only the leaving child would move it to a new place in the tree, and it
  /// would be built again from nothing in the middle of its own exit.
  static Widget _layer(Widget child, {required bool leaving}) =>
      IgnorePointer(key: child.key, ignoring: leaving, child: child);

  @override
  Widget build(BuildContext context) {
    final travels = rise != 0 && !MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: Motion.enter,
      reverseDuration: Motion.exit,
      switchInCurve: Motion.easeOut,
      switchOutCurve: Motion.easeOutReversed,
      layoutBuilder: (current, previous) => Stack(
        alignment: alignment,
        children: [
          for (final old in previous) _layer(old, leaving: true),
          if (current != null) _layer(current, leaving: false),
        ],
      ),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: travels
            ? SlideTransition(
                position: Tween(
                  begin: Offset(0, rise),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              )
            : child,
      ),
      child: child,
    );
  }
}
