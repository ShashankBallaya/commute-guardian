import 'package:flutter/material.dart';

/// Every duration and curve the interface moves with.
///
/// One file because the same curve had been typed out by hand in nine places
/// and four other places used a weaker one, so two cards on one screen could
/// settle differently. A screen reads as one object when its parts share one
/// sense of time.
///
/// The clocks that are PRODUCT rules rather than motion stay beside the thing
/// they govern: the 3 second commit window, the 1.2 second hold to end, the
/// countdown rings.
abstract final class Motion {
  /// Entering, settling, answering a press. Fast at once, then slow: the first
  /// 80 ms is what the thumb judges.
  static const easeOut = Cubic(0.23, 1, 0.32, 1);

  /// [easeOut] for an animation that runs BACKWARDS.
  ///
  /// `AnimatedSwitcher` drives the outgoing child from 1 down to 0. Give it
  /// [easeOut] for that and the old child holds near full strength for most of
  /// the swap, so two numbers sit on top of each other. This is the same curve
  /// turned round, so the old child leaves first.
  static const easeOutReversed = Cubic(0.68, 0, 0.77, 0);

  /// Something that travels from one place on the screen to another: it gathers
  /// speed and brakes, as a train does.
  static const travel = Cubic(0.77, 0, 0.175, 1);

  /// A colour or a small state change: a segment, a badge, a label.
  static const swap = Duration(milliseconds: 180);

  /// Something arriving on a screen that is already there.
  static const enter = Duration(milliseconds: 220);

  /// Leaving is faster than arriving. The rider has already moved on.
  static const exit = Duration(milliseconds: 120);

  /// The rider's place moving along the line, once every few minutes. Longer
  /// than anything a thumb waits for, because nothing waits for it.
  static const move = Duration(milliseconds: 420);

  /// Between two items that arrive together.
  static const stagger = Duration(milliseconds: 40);

  /// One screen to the next.
  static const page = Duration(milliseconds: 280);
}

/// Android's own page transition at [Motion.page] instead of 450 ms.
///
/// A SUBCLASS, so the predictive back gesture on Android 14 and later is kept:
/// the peek that follows the thumb belongs to the platform, and only the
/// length of the ordinary push is ours to choose.
class QuickPageTransitionsBuilder extends PredictiveBackPageTransitionsBuilder {
  const QuickPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Motion.page;

  @override
  Duration get reverseTransitionDuration => Motion.page;
}
