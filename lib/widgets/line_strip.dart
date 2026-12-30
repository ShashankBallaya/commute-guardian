import 'package:flutter/material.dart';

import '../data/station_repository.dart';
import '../state/journey_providers.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import 'position_dot.dart';
import 'pressable.dart';
import 'station_name.dart';
import 'settle_size.dart';

/// The rider's own line, running down the top of Home, with the rider on it.
///
/// Five stations and not the network: 127 stations across 124 km leave about
/// 21 px a stop and no label fits. Five names do fit, so the thing stops being
/// a picture and starts being information.
///
/// NO DIRECTION, DECIDED. On Home the rider has not picked a destination, so
/// the app does not know which way they face. The line is drawn AS IT LIES and
/// claims no heading.
///
/// THE WHOLE STATION BLOCK IS THE GPS RETRY. One 8 second fix at launch is a
/// coin flip indoors on an old phone, so a miss must never read as a final
/// verdict. It carries the key `status_chip` because it does the job the old
/// chip did: it says what the app knows about where the rider is.
class HomeLine extends StatelessWidget {
  const HomeLine({
    super.key,
    required this.window,
    required this.state,
    required this.stationName,
    required this.onRetry,
    required this.width,
    required this.topInset,
    required this.room,
  });

  final LineWindow? window;
  final GpsState state;
  final String? stationName;
  final VoidCallback onRetry;

  /// Given rather than measured: this sits inside [FillOrScroll], whose
  /// intrinsic pass a LayoutBuilder cannot answer.
  final double width;

  /// The status bar. The line runs up behind it, off the top of the phone.
  final double topInset;

  /// How tall the drawing may be before it pushes the rows under it off the
  /// screen. It gives up stations rather than do that.
  final double room;

  static const railX = 35.0;
  static const textX = 64.0;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _Layout? fits;
    for (final side in [2, 1, 0]) {
      fits = _Layout.of(context, this, side);
      if (fits.height <= room) break;
    }
    final layout = fits!;
    // AnimatedSize, so arriving at a longer name slides the rows instead of
    // jumping them under a reaching thumb.
    return SettleSize(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: width,
        height: layout.height,
        // Fades when the rider moves a station, which is minutes apart and the
        // one moment this has something new to say. KEYED ON WHAT IS DRAWN, so
        // an unrelated rebuild never blinks it.
        child: AnimatedSwitcher(
          duration: still ? Duration.zero : Motion.enter,
          reverseDuration: still ? Duration.zero : Motion.exit,
          switchInCurve: Motion.easeOut,
          switchOutCurve: Motion.easeOutReversed,
          child: KeyedSubtree(
            key: ValueKey(layout.identity),
            child: _draw(context, layout),
          ),
        ),
      ),
    );
  }

  Widget _draw(BuildContext context, _Layout layout) {
    final palette = context.palette;
    final color = palette.line(layout.window?.lineId);
    final located = state == GpsState.located;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _LinePainter(layout, color, palette.ground),
          ),
        ),
        for (final (i, y) in layout.stops.indexed)
          if (i != layout.current)
            Positioned(
              left: textX,
              right: 22,
              top: y - layout.gap / 2,
              height: layout.gap,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  layout.window!.stationNames[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: TypeScale.stop,
                    fontWeight: FontWeight.w600,
                    color: palette.textSoft,
                  ),
                ),
              ),
            ),
        Positioned(
          left: railX - 19,
          top: layout.here - 19,
          child: located
              ? PositionDot(color: color)
              : _HollowDot(color: color, live: state == GpsState.locating),
        ),
        Positioned(
          left: textX,
          right: 22,
          top: layout.blockTop,
          height: layout.blockHeight,
          child: Semantics(
            button: true,
            hint: 'Finds your station again',
            child: Pressable(
              key: const Key('status_chip'),
              onTap: onRetry,
              child: _Words(layout: layout, color: color, state: state),
            ),
          ),
        ),
      ],
    );
  }
}

class _Words extends StatelessWidget {
  const _Words({
    required this.layout,
    required this.color,
    required this.state,
  });

  final _Layout layout;
  final Color color;
  final GpsState state;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final quiet = TextStyle(
      fontSize: TypeScale.body,
      height: 1.25,
      fontWeight: FontWeight.w600,
      color: palette.textSoft,
    );
    if (state != GpsState.located) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text(
          state == GpsState.locating
              ? 'Locating...'
              : 'Location unavailable. Tap to retry',
          style: quiet,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: layout.labelHeight,
          child: Text("You're near:", maxLines: 1, style: quiet),
        ),
        Text(
          layout.name!,
          maxLines: layout.nameFit.lines,
          overflow: TextOverflow.ellipsis,
          style: layout.nameFit.style.copyWith(color: color),
        ),
      ],
    );
  }
}

/// No position to claim: a ring, never a dot.
class _HollowDot extends StatelessWidget {
  const _HollowDot({required this.color, required this.live});

  final Color color;
  final bool live;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 38,
    child: Center(
      child: Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: context.palette.ground,
          shape: BoxShape.circle,
          border: Border.all(
            color: live ? color : context.palette.textFaint,
            width: 4,
          ),
        ),
      ),
    ),
  );
}

/// Where everything on the line sits, worked out once.
class _Layout {
  _Layout._({
    required this.window,
    required this.stops,
    required this.current,
    required this.here,
    required this.gap,
    required this.blockTop,
    required this.blockHeight,
    required this.labelHeight,
    required this.name,
    required this.nameFit,
    required this.height,
    required this.state,
  });

  factory _Layout.of(BuildContext context, HomeLine line, int side) {
    final scaler = MediaQuery.textScalerOf(context);
    double scaled(double size) => scaler.scale(size);
    final located = line.state == GpsState.located;
    final window = located ? line.window?.near(side) : null;
    final name = located ? line.stationName ?? '' : null;
    final textWidth = line.width - HomeLine.textX - 22;
    final fit = StationFit.of(
      context,
      name ?? '',
      width: textWidth,
      largest: TypeScale.station,
    );

    final gap = (scaled(TypeScale.stop) * 1.35 + 21).clamp(46.0, 90.0);
    final label = scaled(TypeScale.body) * 1.25 + 2;
    final current = window?.currentIndex ?? 0;
    final before = window == null ? 0 : current;
    final after = window == null ? 0 : window.stationNames.length - current - 1;
    // The header icons sit in the first 60.
    var y = line.topInset + 80;
    final stops = <double>[];
    for (var i = 0; i < before; i++) {
      stops.add(y);
      y += gap;
    }
    final blockTop = before == 0 ? y - 22 : y - gap / 2 + 4;
    final double here;
    final double blockHeight;
    if (located) {
      // Level with the middle of the name's first line.
      here = blockTop + label + fit.lineHeight * 0.52;
      blockHeight = label + fit.height;
    } else {
      final lines = line.state == GpsState.locating ? 1 : 2;
      blockHeight = (scaled(TypeScale.body) * 1.25 * lines + 8).clamp(
        56.0,
        160.0,
      );
      here = blockTop + blockHeight / 2;
    }
    if (window != null) stops.add(here);
    y = blockTop + blockHeight + gap / 2 + 4;
    for (var i = 0; i < after; i++) {
      stops.add(y);
      y += gap;
    }
    final last = stops.isEmpty || after == 0
        ? blockTop + blockHeight
        : stops.last;
    final turns = window?.continuesAfter ?? true;
    return _Layout._(
      window: window,
      stops: stops,
      current: window == null ? -1 : current,
      here: here,
      gap: gap,
      blockTop: blockTop,
      blockHeight: blockHeight,
      labelHeight: label,
      name: name,
      nameFit: fit,
      height: last + (turns ? 56 : 24),
      state: line.state,
    );
  }

  final LineWindow? window;
  final List<double> stops;
  final int current;
  final double here;
  final double gap;
  final double blockTop;
  final double blockHeight;
  final double labelHeight;
  final String? name;
  final StationFit nameFit;
  final double height;
  final GpsState state;

  bool get startsHere => !(window?.continuesBefore ?? true);
  bool get turns => window?.continuesAfter ?? true;

  String get identity =>
      '${window?.stationNames.join('|')}#$current#$state#$name'
      '#$startsHere$turns';
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.layout, this.color, this.ground);

  final _Layout layout;
  final Color color;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    const x = HomeLine.railX;
    final stops = layout.stops;
    final path = Path()..moveTo(x, layout.startsHere ? stops.first : 0);
    if (layout.turns) {
      // Down, then round the corner and off the right edge: the line goes on,
      // and this is a window onto it.
      final y = size.height - 2;
      path
        ..lineTo(x, y - 44)
        ..quadraticBezierTo(x, y, x + 44, y)
        ..lineTo(size.width, y);
    } else {
      path.lineTo(x, stops.last);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    for (final (i, y) in stops.indexed) {
      if (i == layout.current) continue;
      canvas
        ..drawCircle(Offset(x, y), 5, Paint()..color = ground)
        ..drawCircle(
          Offset(x, y),
          5,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5,
        );
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.color != color ||
      old.ground != ground ||
      old.layout.identity != layout.identity ||
      old.layout.height != layout.height;
}

/// The five stations to draw and where the rider sits among them.
///
/// A value rather than a widget's own lookup so the rule that picks them can be
/// tested without pumping a screen, which is the house pattern.
class LineWindow {
  const LineWindow({
    required this.stationNames,
    required this.currentIndex,
    this.lineId,
    this.continuesBefore = false,
    this.continuesAfter = false,
  });

  final List<String> stationNames;

  /// Index of the rider's station within [stationNames], which is the MIDDLE
  /// one except at the ends of a line, where the window slides rather than
  /// padding itself with blanks. Standing at CSMT there is nothing behind, so
  /// the rider sits at the top and sees four ahead.
  final int currentIndex;

  /// The line drawn, which decides its colour.
  final String? lineId;

  /// Whether the line carries on past the first station shown, and past the
  /// last. FALSE AT A REAL TERMINUS, and the difference is drawn: the line
  /// runs off the screen where there is more of it, and stops where there is not.
  /// Running on at CSMT would promise a stretch of Mumbai that does not exist.
  final bool continuesBefore;
  final bool continuesAfter;

  /// The same place with at most [side] stations either way, for a phone with
  /// no room for five.
  LineWindow near(int side) {
    final from = (currentIndex - side).clamp(0, stationNames.length);
    final to = (currentIndex + side + 1).clamp(0, stationNames.length);
    return LineWindow(
      stationNames: stationNames.sublist(from, to),
      currentIndex: currentIndex - from,
      lineId: lineId,
      continuesBefore: continuesBefore || from > 0,
      continuesAfter: continuesAfter || to < stationNames.length,
    );
  }

  /// How many stations the strip shows, and it is an odd number so the rider
  /// can sit in the middle.
  static const size = 5;

  /// The rider's line EXTENDED ACROSS ITS THROUGH SERVICES.
  ///
  /// Found on the 3T, 25 Aug 2026, and it is exactly the class of bug a green
  /// test suite cannot see. Standing at Shahad the strip drew Kalyan, Shahad,
  /// Ambivli, Titwala, Khadavli, with the rider second from the top as though
  /// nothing existed behind him. Shahad is on the Kasara branch, whose station
  /// list BEGINS at Kalyan, so the window slid to the start of the list. But a
  /// Kasara train runs through Kalyan and carries on down the trunk to CSMT
  /// while the rider sits still: there is most of Mumbai behind Shahad. The
  /// same `throughServices` the planner uses says so.
  ///
  /// A BRANCH SPLICES ONTO THE TRUNK; THE TRUNK SPLICES ONTO NEITHER. Kalyan
  /// carries two through services, Kasara and Karjat, so a rider on the trunk
  /// has a Y ahead of them and no single strip can draw both. From a branch
  /// there is exactly one way home and the splice is unambiguous. So an
  /// endpoint shared by more than one partner is left alone, which is a real
  /// limit and the honest one: on the trunk the strip stops at Kalyan rather
  /// than guessing which branch the rider wants.
  static (List<String>, bool, bool) _corridor(
    StationRepository repo,
    String lineId,
  ) {
    var ids = [...repo.linesById[lineId]!.stationIds];
    // Set when a corridor stops for OUR reasons rather than the network's: the
    // line really carries on, we just cannot draw which way. That difference is
    // visible, because the rail fades where there is more line and stops clean
    // at a terminus, and a hard stop at Kalyan would call it the end of the
    // Central main.
    var openStart = false;
    var openEnd = false;

    for (final pair in repo.throughServices) {
      if (pair.length != 2 || !pair.contains(lineId)) continue;
      final otherId = pair[0] == lineId ? pair[1] : pair[0];
      final other = repo.linesById[otherId];
      if (other == null) continue;

      // The station the two lines meet at has to be an END of ours, or this is
      // not a through run, it is a crossing.
      final shared = other.stationIds.toSet().intersection(ids.toSet());
      if (shared.length != 1) continue;
      final joint = shared.first;

      // Ambiguous junction: more than one partner meets us here (Kalyan, from
      // the trunk). Draw nothing beyond it rather than pick a branch.
      final partnersHere = [
        for (final p in repo.throughServices)
          if (p.length == 2 && p.contains(lineId))
            if (repo.linesById[p[0] == lineId ? p[1] : p[0]]?.stationIds
                    .contains(joint) ??
                false)
              p,
      ];
      if (partnersHere.length > 1) {
        if (ids.first == joint) {
          openStart = true;
        } else if (ids.last == joint) {
          openEnd = true;
        }
        continue;
      }

      final otherIds = [...other.stationIds];
      if (ids.first == joint) {
        // They run in behind us: put them ahead of our list, ending at the
        // joint, and drop the duplicate.
        if (otherIds.last != joint) {
          final reversed = otherIds.reversed.toList();
          if (reversed.last == joint) {
            otherIds
              ..clear()
              ..addAll(reversed);
          } else {
            continue;
          }
        }
        ids = [...otherIds.sublist(0, otherIds.length - 1), ...ids];
      } else if (ids.last == joint) {
        if (otherIds.first != joint) {
          final reversed = otherIds.reversed.toList();
          if (reversed.first == joint) {
            otherIds
              ..clear()
              ..addAll(reversed);
          } else {
            continue;
          }
        }
        ids = [...ids, ...otherIds.skip(1)];
      }
    }

    return (ids, openStart, openEnd);
  }

  /// The window around [stationId], or null when there is nothing to draw.
  ///
  /// WHICH LINE, at a station that has more than one. Kurla is Central and
  /// Harbour; CSMT is Central and Harbour; Thane is Central and Trans-Harbour.
  /// The strip has to pick one, and picking wrong is cheap here in a way it
  /// never is on the ride path: nothing is announced, nothing is planned, and
  /// the rider's own station is right in the middle either way. So the rule is
  /// one that cannot wobble between launches: the busiest line first (Central,
  /// then Western), and by id after that. Andheri is a Western station with a
  /// Harbour service, and drawing it green would look wrong to anyone who
  /// stands there. If this ever deserves better the answer is the rider's own
  /// history, not a cleverer rule.
  static LineWindow? around(StationRepository? repo, String? stationId) {
    if (repo == null || stationId == null) return null;

    final lineIds = linesThrough(repo, stationId);
    if (lineIds.isEmpty) return null;

    final (ids, openStart, openEnd) = _corridor(repo, lineIds.first);
    final at = ids.indexOf(stationId);
    if (at < 0) return null;

    // A line shorter than the window shows all of itself rather than padding,
    // and by definition nothing continues past either end of it.
    if (ids.length <= size) {
      return LineWindow(
        stationNames: [for (final id in ids) repo.stationsById[id]!.name],
        currentIndex: at,
        lineId: lineIds.first,
        continuesBefore: openStart,
        continuesAfter: openEnd,
      );
    }

    // Slide, do not pad: at a terminus the rider sits at the end of a full
    // window instead of looking at two empty rows.
    var start = at - size ~/ 2;
    if (start < 0) start = 0;
    if (start + size > ids.length) start = ids.length - size;

    return LineWindow(
      stationNames: [
        for (final id in ids.sublist(start, start + size))
          repo.stationsById[id]!.name,
      ],
      currentIndex: at - start,
      lineId: lineIds.first,
      continuesBefore: start > 0 || openStart,
      continuesAfter: start + size < ids.length || openEnd,
    );
  }

  /// The lines [stationId] is on, busiest first.
  static List<String> linesThrough(StationRepository repo, String stationId) =>
      [
        for (final line in repo.linesById.values)
          if (line.stationIds.contains(stationId)) line.id,
      ]..sort(_busiestFirst);

  static int _busiestFirst(String a, String b) {
    int rank(String id) => id.startsWith('central')
        ? 0
        : id.startsWith('western')
        ? 1
        : 2;
    final byRank = rank(a).compareTo(rank(b));
    return byRank != 0 ? byRank : a.compareTo(b);
  }
}
