import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/ride_providers.dart';
import '../state/ride_speed.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/screen_header.dart';
import '../widgets/swap.dart';

/// How fast the train is going. Opened from Screen 4, never part of it.
///
/// WHY IT IS ITS OWN SCREEN. The locked rule is that motion is allowed on
/// Screen 1 and forbidden on Screen 4, and the reason given is not taste:
/// Screen 4 is held in a pocket for 45 minutes. That rule protects a surface
/// that may be rendering while nobody watches. This one is only ever open
/// because a rider deliberately opened it, so it is by definition being looked
/// at, and when the phone goes back in the pocket it is not drawn at all.
///
/// THE NUMBER DOES NOT ANIMATE, and that is a decision rather than an omission.
/// A new reading arrives about once a second while this is open. The animation
/// rule is that something seen that often should not animate: a fade on every
/// tick would blur the one thing the screen exists to show, and cost frames for
/// the privilege. What DOES animate is the change between having a reading and
/// not having one, which is rare, and jarring if it snaps.
///
/// AND NOTHING IS INTERPOLATED BETWEEN FIXES. A needle gliding smoothly from 78
/// to 84 is drawing speeds the train was never measured at. On a product whose
/// whole claim is that it knows where you are, inventing data to look smooth is
/// not a trade worth making.
class SpeedScreen extends ConsumerStatefulWidget {
  const SpeedScreen({super.key, this.lineId, this.stations = const []});

  /// The line the ride is on, for its colour.
  final String? lineId;

  /// The names along the ride, origin first, to say what comes next.
  final List<String> stations;

  @override
  ConsumerState<SpeedScreen> createState() => _SpeedScreenState();
}

class _SpeedScreenState extends ConsumerState<SpeedScreen> {
  /// Drives the STALENESS check and nothing else.
  ///
  /// Without it a screen opened while the stream is dead would show the last
  /// reading forever, because no new fix ever arrives to rebuild it. The rider
  /// would watch a confident 80 km/h on a train standing at a signal. One
  /// second is the smallest useful tick and it costs a comparison.
  Timer? _stale;

  @override
  void initState() {
    super.initState();
    _stale = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _stale?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final speed = ref.watch(rideSpeedProvider);
    final shown = speed.shownKmh(DateTime.now());
    final color = context.palette.line(widget.lineId);

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'Speed',
                backKey: const Key('speed_back'),
                onBack: () => Navigator.of(context).maybePop(),
              ),
              const Spacer(),
              _Readout(kmh: shown, color: color),
              const SizedBox(height: 26),
              _SpeedLine(kmh: shown, maxKmh: speed.maxKmh, color: color),
              const SizedBox(height: 8),
              _FastestLine(maxKmh: speed.maxKmh),
              const SizedBox(height: 26),
              _NextStation(stations: widget.stations),
              const Spacer(flex: 2),
            ],
          ),
        ),
      ),
    );
  }
}

/// The number, or the honest absence of one.
class _Readout extends StatelessWidget {
  const _Readout({required this.kmh, required this.color});

  final Color color;

  final double? kmh;

  @override
  Widget build(BuildContext context) {
    // The ONE animated thing here, and it earns it: this crosses between two
    // states rather than between two values, which happens rarely and looks
    // broken when it snaps. Fade only. No slide: a number
    // that moves as it changes is harder to read, and reading it is the point.
    return Swap(
      alignment: Alignment.bottomLeft,
      child: kmh == null
          ? const _NoReading(key: ValueKey('no_reading'))
          : _Reading(kmh: kmh!, color: color, key: const ValueKey('reading')),
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading({required this.kmh, required this.color, super.key});

  final Color color;

  final double kmh;

  @override
  Widget build(BuildContext context) {
    // WHOLE NUMBERS. A decimal place on a GPS speed is false precision, and it
    // also makes the number change width constantly, which reads as flicker.
    final rounded = kmh.round();
    // A REAL ZERO IS NOT A MISSING READING. The train is standing at a
    // platform, and saying so is more use than a bare 0.
    final stopped = rounded == 0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '$rounded',
          key: const Key('speed_value'),
          textScaler: TextScaler.linear(
            MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.15),
          ),
          style: TextStyle(
            fontSize: TypeScale.hero,
            height: 1,
            fontWeight: FontWeight.w600,
            color: color,
            // Tabular figures, so 88 and 111 do not shove the words sideways
            // once a second.
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 14),
        Flexible(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Text(
              stopped ? 'Stopped' : 'km/h',
              key: const Key('speed_unit'),
              style: TextStyle(
                fontSize: TypeScale.stop,
                height: 1.15,
                fontWeight: FontWeight.w600,
                color: context.palette.textSoft,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// What the screen says when the platform will not say.
///
/// A DASH, NEVER A ZERO. Both platforms report -1 to mean "no reading", and
/// every desk log this project has is full of it. Zero would tell a rider on a
/// moving train that they are stopped, which is the one lie this screen must
/// not tell.
class _NoReading extends StatelessWidget {
  const _NoReading({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const Key('speed_no_reading'),
      // As tall as the number it stands in for, so the line below does not move
      // when the first reading lands.
      height: TypeScale.hero,
      child: Align(
        alignment: const Alignment(-1, 0.75),
        child: Text(
          'Waiting for a GPS reading',
          style: TextStyle(
            fontSize: TypeScale.stop,
            fontWeight: FontWeight.w600,
            color: context.palette.textSoft,
          ),
        ),
      ),
    );
  }
}

/// "Thane in about 3 min", or the bare name when the minutes are not known.
class _NextStation extends ConsumerWidget {
  const _NextStation({required this.stations});

  final List<String> stations;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reached = ref.watch(liveRideProvider).valueOrNull?.reachedIndex ?? -1;
    final timing = ref.watch(arrivalProvider);
    // Before the origin is reached the next name is where the rider stands.
    final next = reached < 0 ? null : stations.elementAtOrNull(reached + 1);
    final minutes = timing.nextMinutes;
    // Its height is held, so the number above never moves.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 28),
      child: next == null
          ? null
          : Text(
              timing.held
                  ? 'Held up. Next: $next'
                  : minutes == null
                  ? 'Next: $next'
                  : '$next in about $minutes min',
              key: const Key('speed_next_station'),
              style: TextStyle(
                fontSize: TypeScale.stop,
                height: 1.2,
                fontWeight: FontWeight.w600,
                color: context.palette.text,
              ),
            ),
    );
  }
}

/// The part a rider repeats to somebody else.
class _FastestLine extends StatelessWidget {
  const _FastestLine({required this.maxKmh});

  final double? maxKmh;

  @override
  Widget build(BuildContext context) {
    // Reserved rather than hidden: appearing from nothing would shift the
    // number above it the first time a fix lands.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 24),
      child: maxKmh == null
          ? null
          : Text(
              'Fastest this ride ${maxKmh!.round()} km/h',
              key: const Key('speed_fastest'),
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: TypeScale.label,
                fontWeight: FontWeight.w600,
                color: context.palette.textSoft,
              ),
            ),
    );
  }
}

/// How fast the train is, against the fastest it has been on this ride: the end
/// of the line is that speed, and the dot is now.
class _SpeedLine extends StatelessWidget {
  const _SpeedLine({
    required this.kmh,
    required this.maxKmh,
    required this.color,
  });

  final double? kmh;
  final double? maxKmh;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final max = maxKmh ?? 0;
    final share = kmh == null || max <= 0 ? 0.0 : (kmh! / max).clamp(0.0, 1.0);
    final still = MediaQuery.disableAnimationsOf(context);
    return ExcludeSemantics(
      child: SizedBox(
        height: 28,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: share),
          // A reading lands about once a second, so the dot glides between them
          // instead of jumping.
          duration: still ? Duration.zero : const Duration(milliseconds: 600),
          curve: Motion.easeOut,
          builder: (context, share, _) => CustomPaint(
            painter: _SpeedPainter(
              share,
              live: kmh != null,
              color: color,
              palette: context.palette,
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeedPainter extends CustomPainter {
  const _SpeedPainter(
    this.share, {
    required this.live,
    required this.color,
    required this.palette,
  });

  final double share;
  final bool live;
  final Color color;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final end = size.width - 7;
    final x = 8.5 + (end - 8.5) * share;
    canvas.drawLine(
      Offset(0, y),
      Offset(end, y),
      Paint()
        ..color = palette.ahead(color)
        ..strokeWidth = 3,
    );
    canvas
      ..drawCircle(Offset(end, y), 6, Paint()..color = palette.ground)
      ..drawCircle(
        Offset(end, y),
        6,
        Paint()
          ..color = palette.ahead(color)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
    if (!live) return;
    canvas
      ..drawLine(
        Offset(0, y),
        Offset(x, y),
        Paint()
          ..color = color
          ..strokeWidth = 4,
      )
      ..drawCircle(Offset(x, y), 13, Paint()..color = palette.ground)
      ..drawCircle(Offset(x, y), 8.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SpeedPainter old) =>
      old.share != share ||
      old.live != live ||
      old.color != color ||
      old.palette != palette;
}
