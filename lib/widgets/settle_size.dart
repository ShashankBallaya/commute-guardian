import 'package:flutter/material.dart';

import '../theme/motion.dart';

/// Lets a block grow and shrink without jumping what sits under it.
///
/// Under reduced motion there is NO AnimatedSize at all, rather than one of
/// zero length. A zero-length one finishes inside the layout that started it,
/// and Flutter refuses that: the screen a rider with "remove animations" on was
/// looking at would have failed to lay out (found 30 Dec 2026).
class SettleSize extends StatelessWidget {
  const SettleSize({
    super.key,
    required this.child,
    this.alignment = Alignment.topCenter,
  });

  final Widget child;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
    return AnimatedSize(
      duration: Motion.enter,
      curve: Motion.easeOut,
      alignment: alignment,
      child: child,
    );
  }
}
