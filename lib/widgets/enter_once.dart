import 'package:flutter/material.dart';

import '../theme/motion.dart';

/// Fades and rises once, the first time it is built.
///
/// Lists that answer from the database a frame or two after their screen opens
/// used to POP IN: an empty screen, then an abruptly full one.
///
/// It runs ONCE per child, not on every rebuild. Give it a key derived from
/// what it wraps, so the State survives the rebuilds that a GPS fix or a
/// database answer cause.
///
/// NOT FOR SCREEN 4, which is held in a pocket for 45 minutes and animates
/// only when the ride itself moves.
class EnterOnce extends StatefulWidget {
  const EnterOnce({super.key, this.index = 0, required this.child});

  /// Place in the stagger. 0 starts at once.
  final int index;
  final Widget child;

  @override
  State<EnterOnce> createState() => _EnterOnceState();
}

class _EnterOnceState extends State<EnterOnce>
    with SingleTickerProviderStateMixin {
  // ONE CLOCK for the wait and the move. It was a Future.delayed in front of a
  // controller, and a timer is not tied to frames: on a slow start every wait
  // ran out before the first frame was drawn and the stagger collapsed into
  // one jump.
  late final Duration _wait = Motion.stagger * widget.index;
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: _wait + Motion.enter,
  )..forward();

  late final CurvedAnimation _in = CurvedAnimation(
    parent: _clock,
    curve: Interval(
      _wait.inMilliseconds / _clock.duration!.inMilliseconds,
      1,
      curve: Motion.easeOut,
    ),
  );

  late final Animation<double> _rise = Tween<double>(
    begin: 8,
    end: 0,
  ).animate(_in);

  @override
  void dispose() {
    _in.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Reduced motion keeps the FADE and drops the RISE. Opacity is not what
    // causes motion sickness; travel is.
    final reduced = MediaQuery.disableAnimationsOf(context);
    return FadeTransition(
      opacity: _in,
      child: reduced
          ? widget.child
          : AnimatedBuilder(
              animation: _rise,
              builder: (context, child) => Transform.translate(
                offset: Offset(0, _rise.value),
                child: child,
              ),
              child: widget.child,
            ),
    );
  }
}
