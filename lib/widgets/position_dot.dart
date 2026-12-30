import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/palette.dart';

/// Where the rider is: a solid dot in the line's colour, with a slow ring that
/// breathes around it.
///
/// THE ONE THING IN THE APP THAT MOVES BY ITSELF, at the owner's ask, because
/// it is the one thing that is live. 2.4 seconds a breath, only the ring moves,
/// and it holds still for a rider who has asked their phone for less motion.
/// Its own repaint layer, so a breath repaints this and nothing else.
class PositionDot extends StatefulWidget {
  const PositionDot({
    super.key,
    required this.color,
    this.radius = 9,
    this.ring = 19,
    this.live = true,
  });

  final Color color;
  final double radius;
  final double ring;

  /// False draws the dot with no ring at all: a place, not a live position.
  final bool live;

  @override
  State<PositionDot> createState() => _PositionDotState();
}

class _PositionDotState extends State<PositionDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(PositionDot old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (widget.live && !still) {
      if (!_breath.isAnimating) _breath.repeat();
    } else {
      _breath
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.square(widget.ring * 2),
      painter: _DotPainter(
        color: widget.color,
        ground: context.palette.ground,
        radius: widget.radius,
        ring: widget.live ? widget.ring : 0,
        breath: _breath,
      ),
    ),
  );
}

class _DotPainter extends CustomPainter {
  _DotPainter({
    required this.color,
    required this.ground,
    required this.radius,
    required this.ring,
    required this.breath,
  }) : super(repaint: breath);

  final Color color;
  final Color ground;
  final double radius;
  final double ring;
  final Animation<double> breath;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    if (ring > 0) {
      final swell = 0.5 + 0.5 * math.cos(breath.value * 2 * math.pi);
      canvas.drawCircle(
        centre,
        ring,
        Paint()..color = color.withValues(alpha: 0.10 + 0.20 * swell),
      );
    }
    // The gap between ring and dot, so the dot never looks smeared.
    canvas
      ..drawCircle(centre, radius + 4, Paint()..color = ground)
      ..drawCircle(centre, radius, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_DotPainter old) =>
      old.color != color ||
      old.ground != ground ||
      old.radius != radius ||
      old.ring != ring;
}
