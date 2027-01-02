import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/journey.dart';
import '../models/line.dart';
import '../models/station.dart';
import '../services/arrival_estimate.dart';
import '../services/ride_numbers.dart';
import '../services/route_legs.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/coach_display.dart';
import '../widgets/pressable.dart';
import '../widgets/pulse_switch.dart';
import '../widgets/settle_size.dart';
import '../widgets/station_line.dart';
import '../widgets/stations_to_go.dart';
import '../widgets/swap.dart';
import '../widgets/trip_bar.dart';

/// Screen 4, Travel Mode. The app's home for the whole journey.
///
/// Everything here is drawn from ONE number, [reachedIndex], which the
/// service's own RideProgress publishes. The UI could re-derive it from the raw
/// fixes and deliberately does not: that would be a second projector against
/// the same chain, and this project has been bitten by that shape before.
///
/// ONE LOUD THING, the next station, on the display of a Mumbai local (the
/// owner's pick, 31 Dec 2026). The line under it says where and when, the rows
/// under that say what is on, and End journey stays quiet until it is held.
///
/// WHAT MOVES: a word or a number when it changes, the rider's place along the
/// line when a station passes, and the dot's slow ring. Both stop with the screen,
/// because Flutter draws no frames for a phone that is locked in a pocket,
/// which is where this ride is spent.
class TravelModeScreen extends StatelessWidget {
  const TravelModeScreen({
    super.key,
    required this.journey,
    required this.reachedIndex,
    this.atStation = false,
    required this.wakeChoice,
    required this.wakeEnabled,
    required this.onWakeEnabled,
    required this.crowdMode,
    required this.pulseIntervalSeconds,
    required this.onCrowdMode,
    required this.onEndJourney,
    this.timing = noTiming,
    this.times = RideTimes.none,
    this.tripBar,
    this.onOpenMap,
    this.linesById = const {},
    this.corner,
  });

  /// The network's lines, so the ride is drawn in their colours.
  final Map<String, Line> linesById;

  /// What sits in the top corner: the sun and moon switch on a real ride.
  /// Passed in, because this screen takes callbacks and knows no providers.
  final Widget? corner;

  /// Opens the map, from the trip bar.
  ///
  /// A callback rather than a `Navigator.push` in here, because Screen 4 has
  /// never known what a route is: it takes callbacks and knows nothing about
  /// the service isolate or the navigator, and that is why two hosts can share
  /// it without drifting.
  final VoidCallback? onOpenMap;

  final Journey journey;

  /// Index into [Journey.chain] of the last station provably reached, or -1
  /// before the first.
  final int reachedIndex;

  /// Whether the train is standing IN the station at [reachedIndex]. The
  /// service's RideProgress decides this; the screen never re-derives it, for
  /// the same reason it does not re-derive [reachedIndex].
  final bool atStation;

  final WakeChoice wakeChoice;

  /// Whether the alarm will fire on THIS ride.
  ///
  /// It is per journey and resets to armed at every Start, which is enforced in
  /// the service rather than promised here: a remembered "off" is how somebody
  /// misses their stop in October having switched it off in August.
  ///
  /// ONE control since 30 Dec 2026, the switch on the row. A pill beside the
  /// count said the same thing a second time.
  final bool wakeEnabled;

  final ValueChanged<bool> onWakeEnabled;

  /// CROWD MODE LIVES HERE NOW, and not only in Settings, since 12 Aug 2026.
  ///
  /// It is a decision about the train the rider is standing in, not about the
  /// app: you find out the carriage is packed when the doors open, which is
  /// long after you last looked at Settings. Owner's call, and it is the right
  /// one; Screen 1 was considered and rejected, because you have not boarded
  /// yet and Screen 1's whole design is two taps to a ride.
  ///
  /// It is the SAME setting Settings writes, not a per-ride copy. Two controls
  /// for one behaviour is the disease that got the wake toggle deleted on
  /// 11 Aug; this is one setting with a second, better-placed door.
  final bool crowdMode;

  /// The cadence in force, or NULL when the pulse is off. Crowd mode is already
  /// folded in by [AppSettings.pulseIntervalSeconds]. Passed in rather than
  /// re-derived, for the same reason [reachedIndex] is: one place folds it, and
  /// a screen that worked it out again could disagree with the ride.
  final int? pulseIntervalSeconds;

  final ValueChanged<bool> onCrowdMode;

  /// Held to confirm. An accidental brush must never end a ride the rider is
  /// asleep on.
  final VoidCallback onEndJourney;

  /// The time left, from `arrival_estimate.dart`. Most of a long ride has none,
  /// and the bar then gives the distance rather than a guess.
  final RideTiming timing;

  /// The clock times along the line.
  final RideTimes times;

  /// Wraps the trip bar with whatever knows the speed. NULL HIDES THE BAR,
  /// which is how this screen stays pumpable on its own in a test.
  final Widget Function(Widget Function(double? kmh) bar)? tripBar;

  List<Station> get _chain => journey.chain;

  /// Stations still ahead, destination included.
  int get _stationsRemaining =>
      (_chain.length - 1 - reachedIndex).clamp(0, 999);

  String get _destinationName => _chain.isEmpty ? '' : _chain.last.name;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final stops = routeStops(journey, linesById);
    // The line the rider is on NOW, so the count changes colour with the train.
    final here = reachedIndex.clamp(0, stops.isEmpty ? 0 : stops.length - 1);
    final color = palette.line(stops.isEmpty ? null : stops[here].lineId);
    final last = _chain.length - 1;
    final arrived = reachedIndex >= last;
    final next = _chain.isEmpty
        ? null
        : _chain[(reachedIndex + 1).clamp(0, last)];
    return Scaffold(
      body: SafeArea(
        // On a tablet or an open foldable the ride stays one column that the
        // eye can cross, in the middle.
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 22, 16),
              // Very large text grows as far as the phone is wide enough for a
              // station's name beside its time, and no further.
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: math
                    .min(
                      MediaQuery.sizeOf(context).width / 225,
                      MediaQuery.sizeOf(context).height / 475,
                    )
                    .clamp(1.2, 2.0),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final scale = MediaQuery.textScalerOf(context).scale(1);
                    // Room measured in lines of text, not in pixels: a tall phone
                    // at a large text size is a short one.
                    final room = box.maxHeight / scale.clamp(1.0, 2.0);
                    final short = room < 620;
                    final controls = _RideControls(
                      color: color,
                      choice: wakeChoice,
                      wakeEnabled: wakeEnabled,
                      onWakeEnabled: onWakeEnabled,
                      destinationName: _destinationName,
                      chainLength: _chain.length,
                      crowdMode: crowdMode,
                      pulseIntervalSeconds: pulseIntervalSeconds,
                      onCrowdMode: onCrowdMode,
                      short: short,
                      brief: short && scale > 1.15,
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _inset(
                          StationsToGo(
                            stationsRemaining: _stationsRemaining,
                            color: color,
                            corner: corner,
                          ),
                        ),
                        SizedBox(height: short ? 0 : 6),
                        if (next != null)
                          _inset(
                            CoachDisplay(
                              name: next.name,
                              nameMr: next.nameMr,
                              // The train they are on, not the one they change to.
                              color: color,
                              minutes: arrived
                                  ? null
                                  : minutesToNext(reachedIndex, timing, times),
                              arrived: arrived,
                              compact: room < 500,
                            ),
                          ),
                        SizedBox(height: short ? 6 : 12),
                        Expanded(
                          child: StationLine(
                            stops: stops,
                            color: color,
                            reachedIndex: reachedIndex,
                            atStation: atStation,
                            times: times,
                            wakesAt: wakesAt(
                              journey,
                              reachedIndex: reachedIndex,
                              enabled: wakeEnabled,
                              choice: wakeChoice,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // At a large text size on a small phone the switches
                        // could push End journey off the screen. They take at
                        // most this much and scroll inside it, with the wake
                        // switch first.
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: box.maxHeight * 0.4,
                          ),
                          child: SingleChildScrollView(
                            physics: const ClampingScrollPhysics(),
                            child: _inset(controls),
                          ),
                        ),
                        if (tripBar case final bar?) ...[
                          SizedBox(height: short ? 4 : 8),
                          _inset(
                            bar((kmh) {
                              return TripBar(
                                key: const Key('open_map'),
                                kmh: kmh,
                                timing: timing,
                                kmLeft: kmToStop(_chain, reachedIndex, times),
                                onTap: onOpenMap ?? () {},
                              );
                            }),
                          ),
                        ],
                        const SizedBox(height: 8),
                        _inset(EndJourneyButton(onConfirmed: onEndJourney)),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Where the alarm starts: the station before each place the rider has to
  /// get off, which is where WakeEscalation arms. Empty with the alarm off.
  /// A ride too short to have such a station starts it on the approach, and
  /// the row under the line says so.
  static Set<int> wakesAt(
    Journey journey, {
    required int reachedIndex,
    required bool enabled,
    WakeChoice choice = WakeChoice.oneStationBefore,
  }) {
    if (!enabled) return const {};
    final chain = journey.chain;
    return wakeStations(chain, {
      for (final change in journey.interchanges) change.stationId,
    }, reachedIndex)..removeWhere(
      (i) => i == chain.length - 2 && choice != WakeChoice.oneStationBefore,
    );
  }
}

/// The page margin is 22, and the line's own area starts 8 before it: the ring
/// round the rider's dot is wider than the line and a list clips at its edge.
Widget _inset(Widget child) =>
    Padding(padding: const EdgeInsets.only(left: 8), child: child);

/// When the wake alert fires. REPORTED BY THE SCREEN, not chosen on it.
///
/// Fixed at [oneStationBefore] today, which is what the engine actually does,
/// and the screen states it rather than offering it (see [_WakeCard]). Choosing
/// the distance is a Guardian Plus surface per the locked monetization design:
/// free gets the pre-warning, Plus sells the CHOICE and never adequacy. When
/// Plus exists it belongs in Settings, before a ride, not on the screen a
/// half-asleep rider is holding.
///
/// IT WAS CALLED lastTwoStations UNTIL 4 SEP 2026, AND THE NAME WAS A CLAIM
/// NOBODY CHECKED. WakeEscalation arms at chain[targetIndex - 1], the station
/// IMMEDIATELY before the critical one, and has since it was written: the
/// design locked one station in three separate decisions. The name, the
/// sentence on the card and CLAUDE.md's monetization line all drifted to two.
/// The engine is the one that is right, because an early ladder does not annoy,
/// it SPENDS the alarm: on the 21 Aug 2026 ride an early wake near Diva was
/// acknowledged, and that acknowledgement resolved Kalyan so the real alarm
/// could never fire. wake_copy_guard_test.dart now reads both sides and fails
/// when they disagree. CLAUDE.md still says two stations and is the owner's
/// line to settle.
///
/// It has never touched leadTimeS, which stays locked at 90 s, nor the rule
/// that one acknowledgement stands the ladder down permanently.
enum WakeChoice {
  /// Warned at the station before the destination, then again on arrival.
  oneStationBefore,

  /// Only the destination.
  onlyDestination,
}

/// What is on for this ride, and the way to change it.
///
/// EVERY ROW WITH A SWITCH MEANS "YOU MAY CHANGE THIS". The wake row once had
/// none, and the owner reported that he could not tell the alarm could be
/// switched at all.
class _RideControls extends StatelessWidget {
  const _RideControls({
    required this.color,
    required this.choice,
    required this.wakeEnabled,
    required this.onWakeEnabled,
    required this.destinationName,
    required this.chainLength,
    required this.crowdMode,
    required this.pulseIntervalSeconds,
    required this.onCrowdMode,
    required this.short,
    required this.brief,
  });

  /// Little height AND large text: the longest sentence gives up its second
  /// half so that the rider's own place stays on the screen.
  final bool brief;

  /// The phone has little height, so the rows close up to their 48 dp floor.
  final bool short;

  final Color color;
  final WakeChoice choice;
  final bool wakeEnabled;
  final ValueChanged<bool> onWakeEnabled;
  final String destinationName;

  /// Stations on the ride, origin included.
  final int chainLength;
  final bool crowdMode;
  final int? pulseIntervalSeconds;
  final ValueChanged<bool> onCrowdMode;

  /// THE ROW MUST AGREE WITH THE PILL. On the device the first build of the
  /// toggle showed "Wake-up off" directly above "Wake me up, 2 stations before
  /// Kalyan", which is the screen contradicting itself in the two places a
  /// rider looks before pocketing the phone.
  ///
  /// AND IT MUST AGREE WITH THE ROUTE. "2 stations before Ambivli" was printed
  /// on a Shahad to Ambivli ride, which contains no such station: the wording
  /// was a constant that never looked at the chain. Owner found it 13 Aug 2026
  /// at the desk. On a route this short the ladder arms at the destination's
  /// own approach fence, so "as you approach" is what actually happens.
  ///
  /// AND, ABOVE ALL, IT MUST AGREE WITH THE ENGINE. That 13 Aug fix corrected
  /// the two-station CHAIN case and never the COUNT, which stayed at two while
  /// WakeEscalation armed at one. Corrected 4 Sep 2026 and now guarded by
  /// wake_copy_guard_test.dart, which parses the number out of the line below.
  /// Keep the digit and the words "station"/"stations before" here: the guard
  /// reads them.
  String get _line => switch (wakeEnabled) {
    false when brief => 'Off for this journey.',
    false => 'Off for this journey. Stations are still announced.',
    true => switch (choice) {
      WakeChoice.oneStationBefore when chainLength <= 2 =>
        'as you approach $destinationName',
      WakeChoice.oneStationBefore => '1 station before $destinationName',
      WakeChoice.onlyDestination => 'at $destinationName',
    },
  };

  /// The cadence in the rider's words. Seconds below a minute are said in
  /// seconds, because "0.75 minutes" is nobody's idea of a packed train.
  String get _pulseLine {
    final seconds = pulseIntervalSeconds;
    // Null is the pulse switched off, which is a real state a rider chose and
    // not a missing value. Said plainly rather than left blank.
    if (seconds == null || seconds <= 0) return 'Off';
    if (seconds < 60) return 'Every $seconds seconds';
    final minutes = seconds ~/ 60;
    return 'Every $minutes ${minutes == 1 ? 'minute' : 'minutes'}';
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _ControlRow(
        title: 'Wake me up',
        detail: _line,
        short: short,
        trailing: PulseSwitch(
          key: const Key('wake_switch'),
          value: wakeEnabled,
          onChanged: onWakeEnabled,
        ),
        // The whole row is the target: a rider on a moving train is aiming with
        // a thumb.
        onTap: () => onWakeEnabled(!wakeEnabled),
      ),
      _ControlRow(
        title: 'Pocket Pulse',
        detail: _pulseLine,
        short: short,
        trailing: PulseSwitch(
          key: const Key('pulse_switch'),
          value: crowdMode,
          onChanged: onCrowdMode,
        ),
        onTap: () => onCrowdMode(!crowdMode),
      ),
    ],
  );
}

class _ControlRow extends StatelessWidget {
  const _ControlRow({
    required this.title,
    required this.trailing,
    required this.onTap,
    required this.detail,
    required this.short,
  });

  final bool short;

  final String title;
  final String detail;
  final Widget trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return PressableRow(
      onTap: onTap,
      radius: 0,
      child: Container(
        constraints: BoxConstraints(minHeight: short ? 48 : 54),
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.hairline)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: TypeScale.button,
                      height: 1.15,
                      fontWeight: FontWeight.w600,
                      color: palette.text,
                    ),
                  ),
                  SettleSize(
                    alignment: Alignment.topLeft,
                    child: Swap(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        detail,
                        key: ValueKey(detail),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: TypeScale.small,
                          height: 1.15,
                          fontWeight: FontWeight.w600,
                          color: palette.textSoft,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            // The control is drawn 52 wide in the middle of a wider target.
            Transform.translate(offset: const Offset(6, 0), child: trailing),
          ],
        ),
      ),
    );
  }
}

class EndJourneyButton extends StatefulWidget {
  const EndJourneyButton({super.key, required this.onConfirmed});

  final VoidCallback onConfirmed;

  @override
  State<EndJourneyButton> createState() => _EndJourneyButtonState();
}

class _EndJourneyButtonState extends State<EndJourneyButton> {
  static const _holdDuration = Duration(milliseconds: 1200);

  bool _held = false;
  Timer? _holdTimer;

  /// THE FILL AND THE CONFIRMATION MUST BE THE SAME EVENT.
  ///
  /// This used to fire on GestureDetector.onLongPress, which lands at Flutter's
  /// ~500 ms long-press threshold while the fill animates over 1200 ms. The
  /// journey therefore ended when the bar was about 40 percent across: the
  /// screen promised one thing and the button did another, on the one control
  /// that can stop a rider being woken. The timer runs for exactly the fill's
  /// duration, so what the rider watches IS what they are waiting for.
  void _setHeld(bool held) {
    if (_held == held) return;
    setState(() => _held = held);

    _holdTimer?.cancel();
    if (held) {
      _holdTimer = Timer(_holdDuration, () {
        if (!mounted) return;
        setState(() => _held = false);
        widget.onConfirmed();
      });
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final reduced = MediaQuery.disableAnimationsOf(context);
    Widget face(Color fill, Color ink) => Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: fill,
      alignment: Alignment.center,
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 9,
        children: [
          Text(
            'End journey',
            style: TextStyle(
              fontSize: TypeScale.button,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          Text(
            'hold to confirm',
            style: TextStyle(
              fontSize: TypeScale.small,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
        ],
      ),
    );

    return Semantics(
      button: true,
      label: 'End journey',
      hint: 'Double tap and hold to confirm',
      // A screen reader's own hold arrives here rather than as a finger down.
      onLongPress: widget.onConfirmed,
      excludeSemantics: true,
      child: GestureDetector(
        key: const Key('end_journey'),
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setHeld(true),
        onTapUp: (_) => _setHeld(false),
        onTapCancel: () => _setHeld(false),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          // Pale red at rest, and the full crimson runs across it while it is
          // held. Slow on the way in because the rider is deciding, quick on
          // release because the system is only answering.
          // The biggest text sizes stop at 1.4 here: the button is the only
          // thing on the screen this shape and colour, and the room it would
          // take is the rider's own place on the line.
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.4,
            child: Stack(
              children: [
                face(palette.crimsonSoft, palette.onCrimsonSoft),
                Positioned.fill(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: _held ? 1 : 0),
                    duration: reduced
                        ? Duration.zero
                        : _held
                        ? _holdDuration
                        : const Duration(milliseconds: 200),
                    curve: _held ? Curves.linear : Motion.easeOut,
                    builder: (context, share, child) =>
                        ClipRect(clipper: _FromLeft(share), child: child),
                    child: face(Palette.crimson, Palette.onCrimson),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The left [share] of a box.
class _FromLeft extends CustomClipper<Rect> {
  const _FromLeft(this.share);

  final double share;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * share, size.height);

  @override
  bool shouldReclip(_FromLeft old) => old.share != share;
}
