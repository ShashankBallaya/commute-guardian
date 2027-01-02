import 'dart:async';

import 'package:flutter/material.dart';

import '../services/arrival_estimate.dart';
import '../services/route_legs.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import 'app_icon.dart';
import 'coach_display.dart' show lineWidth;
import 'position_dot.dart';
import 'station_name.dart';
import 'swap.dart';

/// The ride as a line: what is behind in one row, where the rider is, and every
/// station still to come, each with its clock time when one is known.
///
/// THE RIDER'S STOP IS ALWAYS ON SCREEN. On a ride too long for the phone the
/// stations between scroll and the stop stays at the foot of the line, because
/// it is the one name this screen exists for.
///
/// THE TRAIN MOVES, THE LINE DOES NOT JUMP. Every station keeps its identity,
/// so passing one slides the rows up, folds the old station into the "passed"
/// row and lets the rider's dot travel to its new place.
class StationLine extends StatelessWidget {
  const StationLine({
    super.key,
    required this.stops,
    required this.color,
    required this.reachedIndex,
    required this.atStation,
    required this.times,
    required this.wakesAt,
  });

  final List<RouteStop> stops;
  final Color color;
  final int reachedIndex;
  final bool atStation;
  final RideTimes times;

  /// The places on the chain where the alarm starts.
  final Set<int> wakesAt;

  @override
  Widget build(BuildContext context) {
    if (stops.isEmpty) return const SizedBox.shrink();
    return EveryMinute(builder: _line);
  }

  Widget _line(BuildContext context, DateTime now) {
    final palette = context.palette;
    final last = stops.length - 1;
    Color colorAt(int i) {
      final id = stops[i.clamp(0, last)].lineId;
      return id == null ? color : palette.line(id);
    }

    String? time(int i) => switch (times.at(i)) {
      final at? => clockWords(context, at),
      null => null,
    };

    String? caption(int i) {
      if (wakesAt.contains(i)) {
        final at = times.at(i);
        if (at == null) return 'Wakes you here';
        final minutes = (at.difference(now).inSeconds / 60).round();
        return minutes < 1 ? 'Wakes you now' : 'Wakes you in $minutes min';
      }
      return stops[i].isChange ? 'Change here' : null;
    }

    // AT A STATION, OR BETWEEN TWO. Naming the station IS the position when the
    // rider is in it, so there is one row, not two. "You are here" only appears
    // when the honest answer is that there is no station to name. (A train that
    // stood at Vithalwadi once told the rider they were somewhere past it.)
    final reached = reachedIndex.clamp(-1, last);
    final atNamedStation = atStation && reached >= 0;
    final all = <_Spot>[
      if (reached > 0)
        _Spot(
          'passed',
          _SpotKind.passed,
          reached == 1 ? '1 station passed' : '$reached stations passed',
          colorAt(0),
        ),
      if (reached >= 0)
        _Spot(
          's$reached',
          atNamedStation ? _SpotKind.here : _SpotKind.passed,
          stops[reached].name,
          colorAt(reached),
          time: atNamedStation ? clockWords(context, now) : time(reached),
          caption: atNamedStation && stops[reached].isChange
              ? 'Change here'
              : null,
        ),
      if (!atNamedStation)
        _Spot(
          'here',
          _SpotKind.here,
          'You are here',
          colorAt(reached),
          time: clockWords(context, now),
        ),
      for (var i = reached + 1; i < last; i++)
        _Spot(
          's$i',
          _SpotKind.ahead,
          stops[i].name,
          colorAt(i),
          isChange: stops[i].isChange,
          wakes: wakesAt.contains(i),
          time: time(i),
          caption: caption(i),
        ),
    ];
    final arrived = reached >= last;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 4.0);

    return LayoutBuilder(
      builder: (context, box) {
        final stopTime = arrived ? null : time(last);
        final timeWidth = _timeWidth(context);
        final fit = StationFit.of(
          context,
          stops.last.name,
          // Room for the time is always kept, so the name does not change size
          // when the time appears.
          width: box.maxWidth - 8 - _textX - timeWidth - 10,
          largest: TypeScale.destination,
        );
        final stopHeight = arrived ? 0.0 : fit.height + 14;
        final labelWidth = box.maxWidth - 8 - _textX - timeWidth - 10;
        final free = box.maxHeight - stopHeight;
        final captions = all.where((r) => r.caption != null).length;
        final rowHeight = 36.0 * scale;
        // Room for hardly anything (a small phone at a large text size): what
        // has passed goes first, so the rider's own place is always on screen.
        final cramped = free < rowHeight * 3.5;
        // Then the count of stations passed, which the line can do without.
        final tight = all.length * rowHeight > free;
        final shown = cramped
            ? [...all.skipWhile((r) => r.kind == _SpotKind.passed)]
            : tight
            ? [
                for (final row in all)
                  if (row.id != 'passed') row,
              ]
            : all;
        // A short ride on a tall phone breathes a little. A long one closes up.
        final step = shown.isEmpty
            ? rowHeight
            : ((free - captions * 18 * scale) / shown.length).clamp(
                34.0 * scale,
                42.0 * scale,
              );
        final rows = [
          for (final spot in shown)
            _Placed(
              spot,
              inline:
                  spot.caption == null ||
                  lineWidth(context, TextSpan(text: spot.label, style: _name)) +
                          10 +
                          lineWidth(
                            context,
                            TextSpan(text: spot.caption, style: _under),
                          ) <=
                      labelWidth,
              step: step,
              scale: scale,
            ),
        ];
        final height = rows.fold(0.0, (sum, row) => sum + row.height);
        final fits = height + stopHeight <= box.maxHeight;
        Widget list = _ComesBack(
          child: _Rows(rows: rows, height: height, runsOn: !arrived),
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
                stops: [0, 0.82, 1],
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
                  painter: _StopPainter(
                    color: rows.isEmpty ? color : rows.last.spot.color,
                    ring: colorAt(last),
                    palette: palette,
                    centreY: 12 + fit.lineHeight / 2,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(left: _textX, top: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            stops.last.name,
                            semanticsLabel: '${stops.last.name}, your stop',
                            style: fit.style.copyWith(color: palette.text),
                          ),
                        ),
                        SizedBox(
                          height: fit.lineHeight,
                          child: _Time(
                            stopTime,
                            color: palette.text,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  static double _timeWidth(BuildContext context) =>
      lineWidth(context, TextSpan(text: '00:00', style: _clock));
}

const _railX = 13.0;
const _textX = 40.0;

const _name = TextStyle(
  fontSize: TypeScale.stop,
  height: 1.15,
  fontWeight: FontWeight.w700,
);
const _under = TextStyle(
  fontSize: TypeScale.small,
  height: 1.15,
  fontWeight: FontWeight.w600,
);
const _clock = TextStyle(
  fontSize: 17,
  height: 1.15,
  fontWeight: FontWeight.w700,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// "6:53", or "18:53" on a phone set to 24 hours.
String clockWords(BuildContext context, DateTime at) {
  final minute = '${at.minute}'.padLeft(2, '0');
  if (MediaQuery.alwaysUse24HourFormatOf(context)) return '${at.hour}:$minute';
  return '${at.hour % 12 == 0 ? 12 : at.hour % 12}:$minute';
}

/// "6:53 pm", for a time that is read later or by somebody else.
String dayClockWords(BuildContext context, DateTime at) =>
    MaterialLocalizations.of(context)
        .formatTimeOfDay(
          TimeOfDay.fromDateTime(at),
          alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
        )
        .toLowerCase();

/// Redraws at the turn of each minute, and only while it is on screen.
class EveryMinute extends StatefulWidget {
  const EveryMinute({super.key, required this.builder});

  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  State<EveryMinute> createState() => _EveryMinuteState();
}

class _EveryMinuteState extends State<EveryMinute> {
  Timer? _turn;

  @override
  void dispose() {
    _turn?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    _turn?.cancel();
    _turn = Timer(
      Duration(milliseconds: 60020 - now.second * 1000 - now.millisecond),
      () {
        if (mounted) setState(() {});
      },
    );
    return widget.builder(context, now);
  }
}

/// A list the rider may look ahead in, and that then returns to where they
/// are. A half-asleep glance must find "You are here", not the place the thumb
/// left the list at ten minutes ago.
class _ComesBack extends StatefulWidget {
  const _ComesBack({required this.child});

  final Widget child;

  @override
  State<_ComesBack> createState() => _ComesBackState();
}

class _ComesBackState extends State<_ComesBack> {
  final _scroll = ScrollController();
  Timer? _idle;

  @override
  void dispose() {
    _idle?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification note) {
    if (note is ScrollStartNotification) _idle?.cancel();
    // Never under a screen reader, where scrolling IS reading.
    if (note is ScrollEndNotification &&
        note.metrics.pixels > 0 &&
        !MediaQuery.accessibleNavigationOf(context)) {
      _idle?.cancel();
      _idle = Timer(const Duration(seconds: 8), _back);
    }
    return false;
  }

  void _back() {
    if (!mounted || !_scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) return _scroll.jumpTo(0);
    _scroll.animateTo(0, duration: Motion.move, curve: Motion.travel);
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: SingleChildScrollView(
          controller: _scroll,
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.only(left: 8),
          child: widget.child,
        ),
      );
}

enum _SpotKind { passed, here, ahead }

@immutable
class _Spot {
  const _Spot(
    this.id,
    this.kind,
    this.label,
    this.color, {
    this.isChange = false,
    this.wakes = false,
    this.time,
    this.caption,
  });

  /// Stays with a station for the whole ride, which is what lets it move.
  final String id;
  final _SpotKind kind;
  final String label;
  final Color color;
  final bool isChange;
  final bool wakes;
  final String? time;
  final String? caption;
}

class _Placed {
  _Placed(
    this.spot, {
    required this.inline,
    required double step,
    required double scale,
  }) : height = inline ? step : step + 18 * scale;

  final _Spot spot;

  /// The caption fits beside the name. Under it when not.
  final bool inline;
  final double height;
}

class _Rows extends StatefulWidget {
  const _Rows({required this.rows, required this.height, required this.runsOn});

  final List<_Placed> rows;
  final double height;

  /// The line goes on past the last row, to the rider's stop.
  final bool runsOn;

  @override
  State<_Rows> createState() => _RowsState();
}

class _RowsState extends State<_Rows> {
  /// Rows that have just gone, on their way out.
  var _leaving = <_Placed>[];
  Timer? _gone;
  bool _first = true;

  @override
  void didUpdateWidget(_Rows old) {
    super.didUpdateWidget(old);
    _first = false;
    final ids = {for (final row in widget.rows) row.spot.id};
    final left = [
      for (final row in old.rows)
        if (!ids.contains(row.spot.id)) row,
    ];
    if (left.isEmpty) {
      _leaving.removeWhere((row) => ids.contains(row.spot.id));
      return;
    }
    _leaving = left;
    _gone?.cancel();
    _gone = Timer(Motion.move, () {
      if (mounted) setState(() => _leaving = []);
    });
  }

  @override
  void dispose() {
    _gone?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final still = MediaQuery.disableAnimationsOf(context);
    final move = still ? Duration.zero : Motion.move;
    final tops = <double>[];
    var y = 0.0;
    for (final row in widget.rows) {
      tops.add(y);
      y += row.height;
    }
    double centre(int i) => tops[i] + widget.rows[i].height / 2;
    final here = widget.rows.indexWhere((r) => r.spot.kind == _SpotKind.here);
    final hereY = here < 0 ? 0.0 : centre(here);

    Widget place(_Placed row, double top, {required bool leaving}) =>
        AnimatedPositioned(
          key: ValueKey(row.spot.id),
          duration: move,
          curve: Motion.travel,
          top: top,
          left: 0,
          right: 0,
          height: row.height,
          child: IgnorePointer(
            ignoring: leaving,
            child: ExcludeSemantics(
              excluding: leaving,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: _first ? 1 : 0, end: leaving ? 0 : 1),
                duration: leaving
                    ? Motion.swap
                    : still
                    ? Motion.enter
                    : Motion.move,
                // A new row waits for the others to make room, or two names sit
                // on top of each other for as long as the move takes.
                curve: leaving || still
                    ? Motion.easeOut
                    : const Interval(0.55, 1, curve: Motion.easeOut),
                builder: (context, seen, child) =>
                    Opacity(opacity: seen, child: child),
                child: _Row(row),
              ),
            ),
          ),
        );

    return AnimatedContainer(
      duration: move,
      curve: Motion.travel,
      height: widget.height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: hereY),
              duration: move,
              curve: Motion.travel,
              builder: (context, at, _) => CustomPaint(
                painter: _RailPainter(
                  centres: [
                    for (var i = 0; i < widget.rows.length; i++) centre(i),
                  ],
                  colors: [for (final row in widget.rows) row.spot.color],
                  here: at,
                  palette: palette,
                  runsOn: widget.runsOn,
                ),
              ),
            ),
          ),
          for (final row in _leaving)
            place(
              row,
              // The old station folds into what has passed. "You are here"
              // fades where the station it reached takes its place.
              row.spot.id == 'here' && here >= 0 ? tops[here] : 0,
              leaving: true,
            ),
          for (final (i, row) in widget.rows.indexed)
            place(row, tops[i], leaving: false),
          if (here >= 0)
            AnimatedPositioned(
              key: const ValueKey('dot'),
              duration: move,
              curve: Motion.travel,
              left: _railX - 17,
              top: hereY - 17,
              child: PositionDot(
                color: widget.rows[here].spot.color,
                radius: 8.5,
                ring: 17,
              ),
            ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.row);

  final _Placed row;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final spot = row.spot;
    final here = spot.kind == _SpotKind.here;
    final soft = spot.kind == _SpotKind.passed;
    final label = AnimatedDefaultTextStyle(
      duration: Motion.enter,
      curve: Motion.easeOut,
      style: DefaultTextStyle.of(context).style
          .merge(_name)
          .copyWith(
            fontWeight: here || spot.wakes ? FontWeight.w700 : FontWeight.w600,
            color: soft ? palette.textSoft : palette.text,
          ),
      child: _Shrink(spot.label),
    );
    final caption = Swap(
      alignment: Alignment.centerLeft,
      child: spot.caption == null
          ? const SizedBox(key: ValueKey('none'))
          : Text(
              spot.caption!,
              key: ValueKey(spot.caption),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: _under.copyWith(color: palette.textSoft),
            ),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: _railX - 14,
          top: row.height / 2 - 14,
          width: 28,
          height: 28,
          child: Swap(child: _node(palette, spot)),
        ),
        Positioned.fill(
          left: _textX,
          child: Row(
            children: [
              Expanded(
                child: row.inline
                    ? Row(
                        children: [
                          Flexible(child: label),
                          if (spot.caption != null) const SizedBox(width: 10),
                          if (spot.caption != null) caption,
                        ],
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [label, const SizedBox(height: 2), caption],
                      ),
              ),
              const SizedBox(width: 10),
              _Time(
                spot.time,
                color: spot.wakes
                    ? spot.color
                    : here
                    ? palette.text
                    : palette.textSoft,
                weight: here || spot.wakes ? FontWeight.w700 : FontWeight.w600,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _node(Palette palette, _Spot spot) {
    if (spot.id == 'here') return const SizedBox(key: ValueKey('none'));
    if (spot.wakes) {
      return DecoratedBox(
        key: const ValueKey('bell'),
        decoration: BoxDecoration(
          color: spot.color,
          shape: BoxShape.circle,
          border: Border.all(
            color: palette.ground,
            width: 2,
            strokeAlign: BorderSide.strokeAlignOutside,
          ),
        ),
        child: Center(
          child: AppIcon(
            AppGlyph.bell,
            size: 18,
            color: palette.onFill,
            weight: 2.4,
          ),
        ),
      );
    }
    final ring = spot.isChange
        ? palette.text
        : spot.kind == _SpotKind.ahead
        ? palette.ahead(spot.color)
        : spot.color;
    return Center(
      key: const ValueKey('stop'),
      child: AnimatedContainer(
        duration: Motion.enter,
        width: 12.5,
        height: 12.5,
        decoration: BoxDecoration(
          color: palette.ground,
          shape: BoxShape.circle,
          border: Border.all(color: ring, width: 2.5),
        ),
      ),
    );
  }
}

/// One line, a little smaller when it has to be, and cut only after that.
class _Shrink extends StatelessWidget {
  const _Shrink(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = lineWidth(
        context,
        TextSpan(text: text, style: DefaultTextStyle.of(context).style),
      );
      final share = width <= box.maxWidth ? 1.0 : box.maxWidth / width;
      return Text(
        text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: share == 1
            ? null
            : TextStyle(
                fontSize: TypeScale.stop * (share * 0.985).clamp(0.72, 1.0),
              ),
      );
    },
  );
}

/// A clock time. It fades from one to the next: it is read, not watched.
class _Time extends StatelessWidget {
  const _Time(this.time, {required this.color, required this.weight});

  final String? time;
  final Color color;
  final FontWeight weight;

  @override
  Widget build(BuildContext context) => Swap(
    alignment: Alignment.centerRight,
    child: time == null
        ? const SizedBox(key: ValueKey('none'))
        : Text(
            time!,
            key: ValueKey(time),
            style: _clock.copyWith(color: color, fontWeight: weight),
          ),
  );
}

/// What is behind the rider is the line's full colour, what is ahead is paler,
/// so the ride can be read at arm's length without reading a word of it.
class _RailPainter extends CustomPainter {
  const _RailPainter({
    required this.centres,
    required this.colors,
    required this.here,
    required this.palette,
    required this.runsOn,
  });

  final List<double> centres;
  final List<Color> colors;
  final double here;
  final Palette palette;
  final bool runsOn;

  @override
  void paint(Canvas canvas, Size size) {
    void rail(double from, double to, Color color, double width) {
      if (to <= from) return;
      canvas.drawLine(
        Offset(_railX, from),
        Offset(_railX, to),
        Paint()
          ..color = color
          ..strokeWidth = width,
      );
    }

    for (final (i, from) in centres.indexed) {
      final to = i + 1 < centres.length
          ? centres[i + 1]
          : runsOn
          ? size.height
          : from;
      final split = here.clamp(from, to < from ? from : to);
      rail(split, to, palette.ahead(colors[i]), 3);
      rail(from, split, colors[i], 4);
    }
  }

  @override
  bool shouldRepaint(_RailPainter old) => true;
}

/// The rider's stop, at the foot of the line.
class _StopPainter extends CustomPainter {
  const _StopPainter({
    required this.color,
    required this.ring,
    required this.palette,
    required this.centreY,
  });

  final Color color;
  final Color ring;
  final Palette palette;
  final double centreY;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = Offset(_railX, centreY);
    canvas
      ..drawLine(
        const Offset(_railX, 0),
        centre,
        Paint()
          ..color = palette.ahead(color)
          ..strokeWidth = 3,
      )
      ..drawCircle(centre, 9.5, Paint()..color = palette.ground)
      ..drawCircle(
        centre,
        9.5,
        Paint()
          ..color = ring
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4,
      );
  }

  @override
  bool shouldRepaint(_StopPainter old) =>
      old.color != color ||
      old.ring != ring ||
      old.palette != palette ||
      old.centreY != centreY;
}
