import 'dart:async';

import 'package:flutter/material.dart';

import '../models/journey.dart';
import '../models/line.dart';
import '../models/station.dart';
import '../services/route_legs.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_icon.dart';
import '../widgets/position_dot.dart';
import '../widgets/pressable.dart';
import '../widgets/pulse_switch.dart';
import '../widgets/station_name.dart';
import '../widgets/swap.dart';
import '../widgets/settle_size.dart';

/// Screen 4, Travel Mode. The app's home for the whole journey.
///
/// Everything here is drawn from ONE number, [reachedIndex], which the
/// service's own RideProgress publishes. The UI could re-derive it from the raw
/// fixes and deliberately does not: that would be a second projector against
/// the same chain, and this project has been bitten by that shape before.
///
/// ONE LOUD THING, the count. The line under it says where, the rows under that
/// say what is on, and End journey stays quiet until it is held.
///
/// WHAT MOVES: the count when it changes, and the rider's dot, whose ring
/// breathes slowly (the owner's ask, 29 Dec 2026). Both stop with the screen,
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
    this.etaLine,
    this.nextMinutes,
    this.onOpenSpeed,
    this.linesById = const {},
    this.corner,
  });

  /// The network's lines, so the ride is drawn in their colours.
  final Map<String, Line> linesById;

  /// What sits in the top corner: the sun and moon switch on a real ride.
  /// Passed in, because this screen takes callbacks and knows no providers.
  final Widget? corner;

  /// Opens the speed screen. NULL HIDES THE ROW, which is how this screen stays
  /// pumpable on its own in a test and how the debug host opts out.
  ///
  /// A callback rather than a `Navigator.push` in here, because Screen 4 has
  /// never known what a route is: it takes callbacks and knows nothing about
  /// the service isolate or the navigator, and that is why two hosts can share
  /// it without drifting.
  final VoidCallback? onOpenSpeed;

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

  /// "about 12 to 16 min", from `arrival_estimate.dart`. Null most of the ride,
  /// and the line is then absent rather than guessed at.
  final String? etaLine;

  /// Minutes to the next station, shown on its own row. Null when not known.
  final int? nextMinutes;

  List<Station> get _chain => journey.chain;

  /// Stations still ahead, destination included.
  int get _stationsRemaining =>
      (_chain.length - 1 - reachedIndex).clamp(0, 999);

  String get _destinationName => _chain.isEmpty ? '' : _chain.last.name;

  /// How many stations are collapsed behind the "N stations passed" row.
  ///
  /// The frame shows the last passed station in full and everything before it
  /// summarised. A rider mid-journey does not want to scroll through where they
  /// have been to find where they are.
  int get _collapsedCount => reachedIndex <= 0 ? 0 : reachedIndex;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final stops = routeStops(journey, linesById);
    // The line the rider is on NOW, so the count changes colour with the train.
    final here = reachedIndex.clamp(0, stops.isEmpty ? 0 : stops.length - 1);
    final color = palette.line(stops.isEmpty ? null : stops[here].lineId);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 22, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _inset(
                _Header(
                  stationsRemaining: _stationsRemaining,
                  etaLine: etaLine,
                  color: color,
                  corner: corner,
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _Chain(
                  stops: stops,
                  color: color,
                  reachedIndex: reachedIndex,
                  atStation: atStation,
                  collapsedCount: _collapsedCount,
                  nextMinutes: nextMinutes,
                ),
              ),
              const SizedBox(height: 8),
              // At a large text size on a small phone the rows below the line
              // could push End journey off the screen. They take at most this
              // much and scroll inside it, with the wake switch first.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight:
                      MediaQuery.sizeOf(context).height *
                      (MediaQuery.textScalerOf(context).scale(1) > 1.5
                          ? (MediaQuery.sizeOf(context).height < 600
                                ? 0.15
                                : 0.32)
                          : 0.43),
                ),
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: _inset(
                    _RideControls(
                      color: color,
                      choice: wakeChoice,
                      wakeEnabled: wakeEnabled,
                      onWakeEnabled: onWakeEnabled,
                      destinationName: _destinationName,
                      chainLength: _chain.length,
                      crowdMode: crowdMode,
                      pulseIntervalSeconds: pulseIntervalSeconds,
                      onCrowdMode: onCrowdMode,
                      onOpenSpeed: onOpenSpeed,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _inset(EndJourneyButton(onConfirmed: onEndJourney)),
            ],
          ),
        ),
      ),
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

class _Header extends StatelessWidget {
  const _Header({
    required this.stationsRemaining,
    required this.etaLine,
    required this.color,
    required this.corner,
  });

  final int stationsRemaining;
  final String? etaLine;
  final Color color;
  final Widget? corner;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // The number is a PICTURE at this size and already readable across a
    // carriage, so a raised text size moves it only a little. The words beside
    // it grow in full.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.15);
    final words = TextStyle(
      fontSize: TypeScale.stop,
      height: 1.15,
      fontWeight: FontWeight.w600,
      color: palette.textSoft,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // It rises as it fades: the count changing IS the news, once
                // every few minutes.
                Swap(
                  rise: 0.35,
                  child: Text(
                    '$stationsRemaining',
                    key: ValueKey(stationsRemaining),
                    textScaler: TextScaler.linear(scale),
                    textHeightBehavior: const TextHeightBehavior(
                      applyHeightToFirstAscent: true,
                      applyHeightToLastDescent: true,
                    ),
                    style: TextStyle(
                      fontSize: TypeScale.hero,
                      height: 1,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                // The number is the headline and never gives way; the words do.
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // "to go", not "to". The owner read "1 station to
                        // Ambivli" as one station BEFORE Ambivli, on a screen
                        // he wrote himself.
                        Text(
                          stationsRemaining == 1
                              ? 'station to go'
                              : 'stations to go',
                          style: words,
                        ),
                        if (etaLine case final eta?) Text(eta, style: words),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        // Its picture sits in the middle of a 48 dp target, so it is pulled out
        // to line up with the edge of everything under it.
        if (corner case final corner?)
          Transform.translate(offset: const Offset(11, 0), child: corner),
      ],
    );
  }
}

/// The ride as a line: what is behind in one row, where the rider is, and every
/// station still to come.
///
/// THE RIDER'S STOP IS ALWAYS ON SCREEN. On a ride too long for the phone the
/// stations between scroll and the stop stays at the foot of the line, because
/// it is the one name this screen exists for.
class _Chain extends StatelessWidget {
  const _Chain({
    required this.stops,
    required this.color,
    required this.reachedIndex,
    required this.atStation,
    required this.collapsedCount,
    required this.nextMinutes,
  });

  final List<RouteStop> stops;
  final Color color;
  final int reachedIndex;
  final bool atStation;
  final int collapsedCount;
  final int? nextMinutes;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (stops.isEmpty) return const SizedBox.shrink();
    Color colorAt(int i) => stops[i.clamp(0, stops.length - 1)].lineId == null
        ? color
        : palette.line(stops[i.clamp(0, stops.length - 1)].lineId);

    // AT A STATION, OR BETWEEN TWO. Naming the station IS the position when the
    // rider is in it, so there is one row, not two. "You are here" only appears
    // when the honest answer is that there is no station to name. (A train that
    // stood at Vithalwadi once told the rider they were somewhere past it.)
    final last = stops.length - 1;
    final atNamedStation = atStation && reachedIndex >= 0;
    final allRows = <_Spot>[
      if (collapsedCount > 0)
        _Spot(
          _SpotKind.passed,
          collapsedCount == 1
              ? '1 station passed'
              : '$collapsedCount stations passed',
          colorAt(0),
        ),
      if (atNamedStation)
        _Spot(
          _SpotKind.here,
          stops[reachedIndex.clamp(0, last)].name,
          colorAt(reachedIndex),
        )
      else ...[
        if (reachedIndex >= 0)
          _Spot(
            _SpotKind.passed,
            stops[reachedIndex.clamp(0, last)].name,
            colorAt(reachedIndex),
          ),
        _Spot(_SpotKind.here, 'You are here', colorAt(reachedIndex)),
      ],
      for (var i = reachedIndex + 1; i < last; i++)
        _Spot(
          _SpotKind.ahead,
          stops[i].name,
          colorAt(i),
          isChange: stops[i].isChange,
          // THE NEXT STATION ONLY. A time on every row would be a timetable,
          // and this is not one. The last leg has the line at the top.
          note: i == reachedIndex + 1 && nextMinutes != null
              ? '$nextMinutes min'
              : null,
        ),
    ];
    final arrived = reachedIndex >= last;
    final scale = MediaQuery.textScalerOf(context).scale(1);

    return LayoutBuilder(
      builder: (context, box) {
        final rowHeight = 36.0 * (scale < 1 ? 1 : scale);
        final fit = StationFit.of(
          context,
          stops.last.name,
          width: box.maxWidth - 8 - _RowPainter.textX,
          largest: TypeScale.destination,
        );
        final stopHeight = arrived ? 0.0 : fit.height + 14;
        // Room for hardly anything (a small phone at a large text size): what
        // has passed goes first, so the rider's own place is always on screen.
        final cramped = box.maxHeight - stopHeight < rowHeight * 3.5;
        final rows = cramped
            ? [...allRows.skipWhile((r) => r.kind == _SpotKind.passed)]
            : allRows;
        final fits = rows.length * rowHeight + stopHeight <= box.maxHeight;
        Widget list = SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.only(left: 8),
          // Arriving at a station removes a row and leaving adds it back. With
          // no transition that reads as broken rather than as movement.
          child: SettleSize(
            alignment: Alignment.topCenter,
            child: Column(
              children: [
                for (final (i, row) in rows.indexed)
                  _ChainRow(
                    spot: row,
                    height: rowHeight,
                    // The line between two stations belongs to the one the
                    // train leaves.
                    above: i == 0 ? null : rows[i - 1],
                    isLast: i == rows.length - 1 && arrived,
                  ),
              ],
            ),
          ),
        );
        if (!fits) {
          // The foot FADES rather than cutting a name in half, so it reads as
          // more line and not as a broken row. Its own layer, because the fade
          // costs an offscreen buffer every time it paints.
          list = RepaintBoundary(
            child: ShaderMask(
              shaderCallback: (rect) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.white, Colors.white, Colors.transparent],
                stops: [0, 0.86, 1],
              ).createShader(rect),
              blendMode: BlendMode.dstIn,
              child: list,
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(child: list),
            if (!arrived)
              Container(
                height: stopHeight,
                padding: const EdgeInsets.only(left: 8),
                child: CustomPaint(
                  painter: _RowPainter(
                    kind: _SpotKind.destination,
                    color: rows.last.color,
                    ringColor: colorAt(last),
                    palette: palette,
                    above: rows.last.color,
                    aboveDone: false,
                    centreY: 12 + fit.lineHeight / 2,
                    below: false,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(
                      left: _RowPainter.textX,
                      top: 12,
                    ),
                    child: Text(
                      stops.last.name,
                      semanticsLabel: '${stops.last.name}, your stop',
                      style: fit.style.copyWith(color: palette.text),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

enum _SpotKind { passed, here, ahead, destination }

class _Spot {
  const _Spot(
    this.kind,
    this.label,
    this.color, {
    this.isChange = false,
    this.note,
  });

  final _SpotKind kind;
  final String label;
  final Color color;
  final bool isChange;
  final String? note;
}

class _ChainRow extends StatelessWidget {
  const _ChainRow({
    required this.spot,
    required this.height,
    required this.above,
    required this.isLast,
  });

  final _Spot spot;
  final double height;
  final _Spot? above;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final here = spot.kind == _SpotKind.here;
    return SizedBox(
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _RowPainter(
                kind: spot.kind,
                color: spot.color,
                ringColor: spot.isChange ? palette.text : null,
                palette: palette,
                above: above?.color,
                aboveDone: above != null && above!.kind == _SpotKind.passed,
                centreY: height / 2,
                below: !isLast,
              ),
            ),
          ),
          if (here)
            Positioned(
              left: _RowPainter.x - 17,
              top: height / 2 - 17,
              child: PositionDot(color: spot.color, radius: 8.5, ring: 17),
            ),
          Positioned.fill(
            left: _RowPainter.textX,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    spot.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: here ? 19.5 : TypeScale.stop,
                      height: 1.15,
                      fontWeight: here ? FontWeight.w700 : FontWeight.w600,
                      color: spot.kind == _SpotKind.passed
                          ? palette.textSoft
                          : palette.text,
                    ),
                  ),
                ),
                if (spot.note case final note?)
                  Text(
                    note,
                    key: const Key('next_station_minutes'),
                    semanticsLabel: 'in about $note',
                    style: TextStyle(
                      fontSize: TypeScale.label,
                      height: 1.15,
                      fontWeight: FontWeight.w600,
                      color: palette.textSoft,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One row's piece of the line, and its stop. What is behind the rider is the
/// line's full colour, what is ahead is paler, so the ride can be read at arm's
/// length without reading a word of it.
class _RowPainter extends CustomPainter {
  const _RowPainter({
    required this.kind,
    required this.color,
    required this.ringColor,
    required this.palette,
    required this.above,
    required this.aboveDone,
    required this.centreY,
    required this.below,
  });

  static const x = 13.0;
  static const textX = 40.0;

  final _SpotKind kind;
  final Color color;
  final Color? ringColor;
  final Palette palette;
  final Color? above;
  final bool aboveDone;
  final double centreY;
  final bool below;

  @override
  void paint(Canvas canvas, Size size) {
    void rail(double from, double to, Color color, {required bool done}) =>
        canvas.drawLine(
          Offset(x, from),
          Offset(x, to),
          Paint()
            ..color = done ? color : palette.ahead(color)
            ..strokeWidth = done ? 4 : 3,
        );
    if (above case final above?) rail(0, centreY, above, done: aboveDone);
    if (below) {
      rail(centreY, size.height, color, done: kind == _SpotKind.passed);
    }
    if (kind == _SpotKind.here) return;
    final stop = kind == _SpotKind.destination;
    final centre = Offset(x, centreY);
    final radius = stop ? 9.5 : 5.0;
    canvas
      ..drawCircle(centre, radius, Paint()..color = palette.ground)
      ..drawCircle(
        centre,
        radius,
        Paint()
          ..color =
              ringColor ??
              (kind == _SpotKind.passed ? color : palette.ahead(color))
          ..style = PaintingStyle.stroke
          ..strokeWidth = stop ? 4 : 2.5,
      );
  }

  @override
  bool shouldRepaint(_RowPainter old) =>
      old.kind != kind ||
      old.color != color ||
      old.ringColor != ringColor ||
      old.palette != palette ||
      old.above != above ||
      old.aboveDone != aboveDone ||
      old.centreY != centreY ||
      old.below != below;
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
    required this.onOpenSpeed,
  });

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
  final VoidCallback? onOpenSpeed;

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
        trailing: PulseSwitch(
          key: const Key('wake_switch'),
          value: wakeEnabled,
          onChanged: onWakeEnabled,
          line: color,
        ),
        // The whole row is the target: a rider on a moving train is aiming with
        // a thumb.
        onTap: () => onWakeEnabled(!wakeEnabled),
      ),
      _ControlRow(
        title: 'Pocket Pulse',
        detail: _pulseLine,
        trailing: PulseSwitch(
          key: const Key('pulse_switch'),
          value: crowdMode,
          onChanged: onCrowdMode,
          line: color,
        ),
        onTap: () => onCrowdMode(!crowdMode),
      ),
      if (onOpenSpeed case final open?)
        _ControlRow(
          key: const Key('open_speed'),
          title: 'Speed',
          trailing: Transform.translate(
            offset: const Offset(-1, 0),
            child: AppIcon(
              AppGlyph.forward,
              size: 22,
              color: context.palette.textSoft,
            ),
          ),
          onTap: open,
        ),
    ],
  );
}

class _ControlRow extends StatelessWidget {
  const _ControlRow({
    super.key,
    required this.title,
    required this.trailing,
    required this.onTap,
    this.detail,
  });

  final String title;
  final String? detail;
  final Widget trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return PressableRow(
      onTap: onTap,
      radius: 0,
      child: Container(
        constraints: BoxConstraints(minHeight: detail == null ? 48 : 54),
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
                  if (detail case final detail?)
                    Text(
                      detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: TypeScale.small,
                        height: 1.15,
                        fontWeight: FontWeight.w600,
                        color: palette.textSoft,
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
