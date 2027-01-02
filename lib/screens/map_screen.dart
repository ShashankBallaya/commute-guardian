import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/journey.dart';
import '../models/line.dart';
import '../services/rail_map.dart';
import '../services/ride_numbers.dart';
import '../services/route_legs.dart';
import '../state/journey_providers.dart';
import '../state/ride_position.dart';
import '../state/ride_providers.dart';
import '../state/ride_speed.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_icon.dart';
import '../widgets/coach_display.dart';
import '../widgets/live_speed.dart';
import '../widgets/ride_map.dart';
import '../widgets/screen_header.dart';
import '../widgets/station_line.dart';
import '../widgets/swap.dart';
import '../widgets/trip_bar.dart';
import 'travel_mode_screen.dart';

/// Where the train is, on a real map, and how fast it goes. Opened from the
/// trip bar and never part of the ride screen, which is the one that has to be
/// read at a glance.
///
/// IT SAYS WHEN IT DOES NOT KNOW. An old place drawn as a fresh one is the one
/// lie a map must not tell, so the dot then reads "About here".
class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key, required this.journey});

  final Journey journey;

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  /// How old a place may be and still be "here". A little more than a speed
  /// gets, because a phone that stands still is asked less often.
  static const _staleAfter = Duration(seconds: 30);

  /// Wider than this is a phone mast talking, and not satellites.
  static const _roughM = 150.0;

  /// No fix arrives to say that no fix arrives.
  Timer? _tick;
  RideTrack? _track;
  RailMap? _trackOn;

  /// The ride as it last was, for a ride that ends under this screen.
  LiveRide? _ride;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// Another line joins this one here or leaves it, which is what makes a
  /// station a place to find one's way by.
  bool _linesPartAt(int i, Map<String, Line> linesById) {
    final chain = widget.journey.chain;
    Set<String> linesOf(int at) => {
      for (final line in linesById.values)
        if (line.stationIds.contains(chain[at].id)) line.id,
    };
    final here = linesOf(i);
    bool differs(int at) {
      final there = linesOf(at);
      return there.length != here.length || !there.containsAll(here);
    }

    return here.length > 1 &&
        ((i > 0 && differs(i - 1)) || (i < chain.length - 1 && differs(i + 1)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final chain = widget.journey.chain;
    _ride = ref.watch(liveRideProvider).valueOrNull ?? _ride;
    final reached = math.min(_ride?.reachedIndex ?? -1, chain.length - 1);
    final arrived = reached >= chain.length - 1;
    final next = chain[(reached + 1).clamp(0, chain.length - 1)];
    final linesById =
        ref.watch(stationRepositoryProvider).valueOrNull?.linesById ??
        const <String, Line>{};
    final stops = routeStops(widget.journey, linesById);
    final color = palette.line(
      stops[reached.clamp(0, stops.length - 1)].lineId,
    );
    final timing = ref.watch(arrivalProvider);
    final times = ref.watch(rideTimesProvider);
    final wakesAt = TravelModeScreen.wakesAt(
      widget.journey,
      reachedIndex: reached,
      enabled: ref.watch(wakeEnabledProvider),
    );

    final map = ref.watch(railMapProvider).valueOrNull;
    if (map != null && map != _trackOn) {
      _trackOn = map;
      _track = RideTrack(map, chain);
    }
    final track = _track;
    final seen = ref.watch(ridePositionProvider);
    final unsure =
        seen == null ||
        seen.accuracyM > _roughM ||
        DateTime.now().difference(seen.at) > _staleAfter;
    final kmLeft = kmToStop(chain, reached, times);

    final soft = TextStyle(
      fontSize: TypeScale.small,
      height: 1.25,
      fontWeight: FontWeight.w600,
      color: palette.textSoft,
    );
    final short =
        MediaQuery.sizeOf(context).height /
            MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.3) <
        620;

    Widget inset(Widget child) => Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: child,
        ),
      ),
    );

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.4,
                child: ScreenHeader(
                  title: 'Map',
                  backKey: const Key('map_back'),
                  onBack: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
            Expanded(
              // Reading it takes a moment on an old phone. It fades in where it
              // belongs, and nothing round it moves.
              child: Swap(
                child: map == null || track == null
                    ? const SizedBox.expand()
                    : Semantics(
                        key: const ValueKey('map'),
                        label: arrived
                            ? 'Map. You are at ${next.name}.'
                            : reached < 0
                            ? 'Map. You are near ${next.name}.'
                            : 'Map. You are between ${chain[reached].name} '
                                  'and ${next.name}.',
                        child: RideMap(
                          map: map,
                          track: track,
                          reachedIndex: reached,
                          fix: seen == null
                              ? null
                              : map.place(seen.lat, seen.lng),
                          unsure: unsure,
                          kmLeftWords: TripBar.kmWords(kmLeft),
                          stops: [
                            for (final (i, stop) in stops.indexed)
                              MapStop(
                                name: stop.name,
                                color: palette.line(stop.lineId),
                                isChange: stop.isChange,
                                isMajor: _linesPartAt(i, linesById),
                                wakes: wakesAt.contains(i),
                                time: switch (times.at(i)) {
                                  final at? => clockWords(context, at),
                                  null => null,
                                },
                              ),
                          ],
                        ),
                      ),
              ),
            ),
            SizedBox(height: short ? 4 : 10),
            inset(
              CoachDisplay(
                name: next.name,
                nameMr: next.nameMr,
                color: color,
                minutes: arrived ? null : minutesToNext(reached, timing, times),
                arrived: arrived,
                compact: short,
              ),
            ),
            SizedBox(height: short ? 6 : 10),
            inset(
              LiveSpeed(
                builder: (kmh) => Swap(
                  child: unsure && kmh == null
                      ? const _Waiting(key: ValueKey('waiting'))
                      : TripBar(
                          key: const ValueKey('speed'),
                          kmh: kmh,
                          timing: timing,
                          kmLeft: kmLeft,
                          fastestKmh: ref.watch(
                            rideSpeedProvider.select((speed) => speed.maxKmh),
                          ),
                        ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(0, short ? 6 : 12, 0, 12),
              child: inset(
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.3,
                  child: Row(
                    children: [
                      Expanded(
                        // A condition of using the map, so it is never cut.
                        child: Text(
                          '© OpenStreetMap contributors',
                          style: soft,
                        ),
                      ),
                      if (track != null)
                        Semantics(
                          label: 'North',
                          excludeSemantics: true,
                          child: Row(
                            children: [
                              Text('N', style: soft),
                              const SizedBox(width: 6),
                              Transform.rotate(
                                // The arrow is drawn to the right.
                                angle: northTurn(track) - math.pi / 2,
                                child: AppIcon(
                                  AppGlyph.arrow,
                                  size: 20,
                                  color: palette.textSoft,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// This screen without a number looked broken on 31 Dec 2026, and the rider
/// closed the app over it. On an iPhone that stops the ride.
class _Waiting extends StatelessWidget {
  const _Waiting({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.fromLTRB(16, 9, 12, 9),
        decoration: BoxDecoration(
          color: palette.well,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Waiting for a GPS reading',
              style: TextStyle(
                fontSize: TypeScale.button,
                height: 1.25,
                fontWeight: FontWeight.w700,
                color: palette.text,
              ),
            ),
            Text(
              'Travel Mode is still on.',
              style: TextStyle(
                fontSize: TypeScale.small,
                height: 1.25,
                fontWeight: FontWeight.w600,
                color: palette.textSoft,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
