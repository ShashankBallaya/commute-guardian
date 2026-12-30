import 'package:flutter/material.dart';

import '../services/route_legs.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/balanced_text.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/position_dot.dart';
import '../widgets/station_name.dart';
import '../widgets/swap.dart';

/// Screen 3, the start of a ride. The moment the rider hands the ride over to
/// their pocket. `preparing_flow.dart` picks between its states:
///
///   A. Finding you, then the commit window: [StartingScreen], one screen in
///      two moments, so the picture carries on instead of being replaced.
///   B. Cannot locate, [CannotLocateScreen].
///   C. Background location refused, [BackgroundLocationScreen].
///   D. Earphones or volume, [PreflightScreen].
///
/// STILL OPEN ON STATE D, and it is a real one. `alarmVolume()` reads the
/// volume of the CURRENT OUTPUT ROUTE. With earphones connected it describes
/// the earphones and says nothing about the phone's own speaker, which is what
/// the alarm falls back to if they run out of battery mid-ride.

/// What the app checked before a ride, in words a rider can act on.
class StartCheck {
  const StartCheck(this.label, {this.good = true});

  final String label;

  /// False draws a mark to look at, never a tick. The ride starts all the
  /// same: the rider was warned one screen earlier and chose to go.
  final bool good;
}

/// Finding the rider, and then the commit window: three seconds in which the
/// ride has not started yet and can be taken back for nothing.
///
/// WHY THE WINDOW EXISTS. Kalyan and Kalwa are one fat finger apart in the
/// picker and the failure mode is waking up in the wrong town. After the ride
/// is real, undoing it costs a junk History row. Here a mis-tap never becomes a
/// ride at all.
///
/// THE DOT IS THE CLOCK. It runs the whole line from the rider's station to
/// their stop in exactly the time that is left to cancel, LINEARLY, because any
/// easing would misstate how long that is. It is also the ride in miniature:
/// every name it passes is a station the phone is about to watch for.
///
/// IT SPEAKS, and that is the half that matters most. A rider who taps and
/// pockets the phone never sees this, so the catch arrives through the
/// earphones. See [CommitAnnouncer].
///
/// EVERY TICK IS A READING. Nothing on this screen is staged progress: a
/// reading the phone would not give is left out rather than guessed.
class StartingScreen extends StatelessWidget {
  const StartingScreen({
    super.key,
    required this.originName,
    required this.destinationName,
    required this.remaining,
    required this.onCancel,
    this.viaLabel,
    this.stops = const [],
    this.lineId,
    this.lastRideMinutes,
    this.gps,
    this.sound,
  });

  /// Null until the fix lands.
  final String? originName;
  final String destinationName;

  /// "via Thane", or null for a ride with no change in it.
  ///
  /// THE WINDOW NAMES THE CORRIDOR on every ride with a change, because the
  /// corridor is where the rider will be woken. IT IS TEXT, NOT A CONTROL: the
  /// choice belongs to the step before this one, where there is time to read.
  final String? viaLabel;

  /// Runs 1.0 to 0.0 over the window. Owned by the flow, so the thing that
  /// commits the ride and the thing the rider watches cannot disagree. NULL
  /// WHILE THE APP IS STILL FINDING THE RIDER, when there is nothing to count.
  final Animation<double>? remaining;

  /// The stations of the ride, both ends included. Empty before there is a plan.
  final List<RouteStop> stops;

  /// The line to draw in before [stops] says better.
  final String? lineId;

  /// How long this same ride took last time, or null if it was never ridden.
  final int? lastRideMinutes;

  final StartCheck? gps;
  final StartCheck? sound;

  final VoidCallback onCancel;

  bool get _finding => remaining == null;

  @override
  Widget build(BuildContext context) {
    final color = context.palette.line(stops.firstOrNull?.lineId ?? lineId);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    // What the words around the line need, so the line can
                    // take the rest. Where this is wrong it scrolls.
                    final words = 270 * scale;
                    return SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _RouteTitle(
                            originName: originName,
                            destinationName: destinationName,
                          ),
                          const SizedBox(height: 4),
                          _facts(context),
                          const SizedBox(height: 24),
                          _RideLine(
                            stops: stops,
                            destinationName: destinationName,
                            color: color,
                            remaining: remaining,
                            width: box.maxWidth,
                            room: (box.maxHeight - words).clamp(
                              96.0,
                              double.infinity,
                            ),
                          ),
                          const SizedBox(height: 22),
                          Swap(
                            alignment: Alignment.centerLeft,
                            child: _Headline(
                              _finding
                                  ? 'Getting ready'
                                  : 'Starting Travel Mode',
                              key: ValueKey(_finding),
                            ),
                          ),
                          const SizedBox(height: 10),
                          _CheckRow(
                            waiting: 'GPS',
                            check: gps,
                            at: 150,
                            color: color,
                            remaining: remaining,
                          ),
                          _CheckRow(
                            waiting: 'Sound',
                            check: sound,
                            at: 500,
                            color: color,
                            remaining: remaining,
                          ),
                          _CheckRow(
                            waiting: 'Wake-up alarm',
                            // One station before, because that is what the
                            // engine does (see wake_copy_guard_test). On a
                            // ride of one stop the station before is the one
                            // the rider is standing at, so no number is given.
                            check: StartCheck(
                              stops.length > 2
                                  ? 'Wakes you 1 station before '
                                        '$destinationName'
                                  : 'Wakes you before $destinationName',
                            ),
                            at: 850,
                            color: color,
                            remaining: remaining,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              AppButton(
                key: Key(_finding ? 'preparing_cancel' : 'starting_cancel'),
                label: 'Cancel',
                tone: ButtonTone.quiet,
                onTap: onCancel,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _facts(BuildContext context) {
    final style = TextStyle(
      fontSize: TypeScale.label,
      height: 1.3,
      fontWeight: FontWeight.w600,
      color: context.palette.textSoft,
    );
    if (_finding) {
      return Text('This can take a few seconds indoors', style: style);
    }
    final count = stops.length - 1;
    final facts = [
      if (count > 0)
        Text(count == 1 ? '1 station' : '$count stations', style: style),
      if (viaLabel case final via?)
        Text(via, key: const Key('starting_via'), style: style),
      if (lastRideMinutes case final minutes?)
        Text('$minutes min last time', style: style),
    ];
    return Wrap(
      children: [
        for (final (i, fact) in facts.indexed) ...[
          if (i > 0) Text(' • ', style: style),
          fact,
        ],
      ],
    );
  }
}

/// The ride as a line of stations, with the rider's dot on it.
class _RideLine extends StatelessWidget {
  const _RideLine({
    required this.stops,
    required this.destinationName,
    required this.color,
    required this.remaining,
    required this.width,
    required this.room,
  });

  final List<RouteStop> stops;
  final String destinationName;
  final Color color;
  final Animation<double>? remaining;
  final double width;
  final double room;

  static const _x = 13.0;
  static const _top = 17.0;
  static const _textX = 40.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final still = MediaQuery.disableAnimationsOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final fit = StationFit.of(
      context,
      destinationName,
      width: width - _textX,
      largest: TypeScale.destination,
    );
    final count = stops.length < 2 ? 2 : stops.length;
    // The stop's name is centred on its ring by its first line.
    final below = fit.height - fit.lineHeight / 2;
    final natural = 33.0 * scale * (count - 1) + 12;
    final longest = room - _top - below;
    final last =
        _top +
        (count == 2 ? 90.0 : natural).clamp(
          60.0,
          longest < 60 ? 60.0 : longest,
        );
    final gap = (last - _top - 12) / (count - 1);
    double yOf(int i) => i == count - 1 ? last : _top + gap * i;

    // EVERY NAME, OR ONLY THE ONES THAT MATTER. A forty station ride has no
    // room for forty names, so it keeps the start, the changes and the stop.
    final every = gap >= 23 * scale;
    var lastLabel = double.negativeInfinity;
    final named = <int>{};
    for (var i = 0; i < stops.length - 1; i++) {
      final fits =
          yOf(i) - lastLabel >= 23 * scale && last - yOf(i) >= 26 * scale;
      if ((every || i == 0 || stops[i].isChange) && fits) {
        named.add(i);
        lastLabel = yOf(i);
      }
    }

    final colors = [
      for (var i = 0; i < count - 1; i++)
        i < stops.length && stops[i].lineId != null
            ? palette.line(stops[i].lineId)
            : color,
    ];
    // The dot is on whichever line it has reached.
    Color colorAt(double y) {
      for (var i = colors.length - 1; i > 0; i--) {
        if (y >= yOf(i)) return colors[i];
      }
      return colors.first;
    }

    final clock = remaining;

    Widget draw(double passed) {
      final here = clock == null || still
          ? _top
          : _top + (last - _top) * passed;
      final elapsedMs = passed * 3000;
      final shown = clock == null
          ? 0.0
          : Curves.easeOutQuart.transform((elapsedMs / 200).clamp(0.0, 1.0));
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _RailPainter(
                ys: [for (var i = 0; i < count; i++) yOf(i)],
                colors: colors,
                ringed: clock != null && gap >= 12,
                changes: [
                  for (final (i, stop) in stops.indexed)
                    if (stop.isChange) i,
                ],
                // With reduced motion the dot stays put and the line fills: the
                // time left is information, the travel is not.
                filledTo: clock == null ? _top : _top + (last - _top) * passed,
                palette: palette,
              ),
            ),
          ),
          if (clock == null)
            _label(
              _top,
              'Finding you',
              palette.text,
              TypeScale.stop,
              FontWeight.w700,
              1,
              0,
            )
          else
            for (final (n, i) in named.indexed)
              _label(
                yOf(i),
                stops[i].name,
                palette.textSoft,
                TypeScale.button,
                FontWeight.w600,
                Curves.easeOutQuart.transform(
                  ((elapsedMs - 40 * (n > 8 ? 8 : n)) / 220).clamp(0.0, 1.0),
                ),
                still ? 0 : 1 - shown,
              ),
          Positioned(
            left: _x - 17,
            top: here - 17,
            child: PositionDot(color: colorAt(here), radius: 8.5, ring: 17),
          ),
        ],
      );
    }

    return SizedBox(
      height: last + below,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: clock == null
                ? draw(0)
                : RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: clock,
                      builder: (_, _) => draw(1 - clock.value),
                    ),
                  ),
          ),
          Positioned(
            left: _textX,
            right: 0,
            top: last - fit.lineHeight / 2,
            child: Text(
              destinationName,
              style: fit.style.copyWith(color: palette.text),
            ),
          ),
        ],
      ),
    );
  }

  Widget _label(
    double y,
    String text,
    Color color,
    double size,
    FontWeight weight,
    double opacity,
    double slide,
  ) => Positioned(
    left: _textX + 6 * slide,
    right: 0,
    top: y - 30,
    height: 60,
    child: Align(
      alignment: Alignment.centerLeft,
      child: Opacity(
        opacity: opacity,
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: size,
            height: 1.1,
            fontWeight: weight,
            color: color,
          ),
        ),
      ),
    ),
  );
}

class _RailPainter extends CustomPainter {
  const _RailPainter({
    required this.ys,
    required this.colors,
    required this.ringed,
    required this.changes,
    required this.filledTo,
    required this.palette,
  });

  final List<double> ys;
  final List<Color> colors;
  final bool ringed;
  final List<int> changes;
  final double filledTo;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    const x = _RideLine._x;
    for (var i = 0; i < colors.length; i++) {
      canvas.drawLine(
        Offset(x, ys[i]),
        Offset(x, ys[i + 1]),
        Paint()
          ..color = palette.ahead(colors[i])
          ..strokeWidth = 3,
      );
      if (filledTo > ys[i]) {
        canvas.drawLine(
          Offset(x, ys[i]),
          Offset(x, filledTo < ys[i + 1] ? filledTo : ys[i + 1]),
          Paint()
            ..color = colors[i]
            ..strokeWidth = 4,
        );
      }
    }
    void ring(double y, double r, double w, Color color) => canvas
      ..drawCircle(Offset(x, y), r, Paint()..color = palette.ground)
      ..drawCircle(
        Offset(x, y),
        r,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = w,
      );
    for (var i = 0; i < ys.length - 1; i++) {
      final change = changes.contains(i);
      if (!ringed && !change && i > 0) continue;
      ring(
        ys[i],
        change ? 6 : 5,
        2.5,
        change
            ? palette.text
            : filledTo >= ys[i]
            ? colors[i]
            : palette.ahead(colors[i]),
      );
    }
    ring(ys.last, 9.5, 4, colors.last);
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.filledTo != filledTo ||
      old.palette != palette ||
      old.ringed != ringed ||
      old.ys.length != ys.length ||
      old.ys.last != ys.last;
}

/// One check: its name while it waits, its answer once the clock reaches it.
class _CheckRow extends StatelessWidget {
  const _CheckRow({
    required this.waiting,
    required this.check,
    required this.at,
    required this.color,
    required this.remaining,
  });

  final String waiting;

  /// Null when the phone would not give a reading: the row says nothing.
  final StartCheck? check;

  /// Milliseconds into the window. The answers are all known before it opens;
  /// they arrive one after another so that three of them can be read.
  final int at;
  final Color color;
  final Animation<double>? remaining;

  @override
  Widget build(BuildContext context) {
    final clock = remaining;
    if (clock == null) return _row(context, false);
    if (check == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: clock,
      builder: (context, _) => _row(context, (1 - clock.value) * 3000 >= at),
    );
  }

  Widget _row(BuildContext context, bool answered) {
    final palette = context.palette;
    final check = this.check;
    final good = check?.good ?? true;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Swap(
        alignment: Alignment.centerLeft,
        child: Row(
          key: ValueKey(answered),
          children: [
            CustomPaint(
              size: const Size(26, 24),
              painter: MarkPainter(
                answered
                    ? (good ? StepMark.done : StepMark.look)
                    : StepMark.waiting,
                color: color,
                palette: palette,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                answered ? check!.label : waiting,
                style: TextStyle(
                  fontSize: TypeScale.body,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: answered ? palette.text : palette.textSoft,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum StepMark { waiting, done, look }

/// A tick in the line's colour, a ring to say "look at this", or a small empty
/// ring for something still to come.
class MarkPainter extends CustomPainter {
  const MarkPainter(
    this.mark, {
    required this.color,
    required this.palette,
    this.centre,
    this.above = false,
    this.below = false,
  });

  final StepMark mark;
  final Color color;
  final Palette palette;

  /// Where the mark sits, or the middle of the box.
  final Offset? centre;

  /// Whether the line runs on past this mark, for a list drawn as a line.
  final bool above;
  final bool below;

  @override
  void paint(Canvas canvas, Size size) {
    final c = centre ?? size.center(Offset.zero);
    final rail = Paint()
      ..color = palette.ahead(color)
      ..strokeWidth = 3;
    if (above) canvas.drawLine(Offset(c.dx, 0), c, rail);
    if (below) canvas.drawLine(c, Offset(c.dx, size.height), rail);
    Paint pen(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (mark) {
      case StepMark.waiting:
        canvas
          ..drawCircle(c, 5, Paint()..color = palette.ground)
          ..drawCircle(c, 5, pen(palette.ahead(color), 2.5));
      case StepMark.done:
        canvas
          ..drawCircle(c, 10.5, Paint()..color = color)
          ..drawPath(
            Path()
              ..moveTo(c.dx - 4.6, c.dy + 0.4)
              ..lineTo(c.dx - 1.3, c.dy + 3.7)
              ..lineTo(c.dx + 4.8, c.dy - 3),
            pen(palette.onFill, 2.4),
          );
      case StepMark.look:
        canvas
          ..drawCircle(c, 10.5, Paint()..color = palette.ground)
          ..drawCircle(c, 10.5, pen(palette.text, 2.5))
          ..drawLine(
            c.translate(0, -5),
            c.translate(0, 1),
            pen(palette.text, 2.6),
          )
          ..drawLine(
            c.translate(0, 5),
            c.translate(0, 5.1),
            pen(palette.text, 2.6),
          );
    }
  }

  @override
  bool shouldRepaint(MarkPainter old) =>
      old.mark != mark ||
      old.color != color ||
      old.palette != palette ||
      old.above != above ||
      old.below != below;
}

/// Screen 3 state B. The fix did not land.
///
/// NOT AN ERROR, and it must not read as one. Standing under a station roof is
/// the ordinary case in Mumbai. The copy says what to DO rather than what went
/// wrong.
class CannotLocateScreen extends StatelessWidget {
  const CannotLocateScreen({
    super.key,
    required this.originName,
    required this.destinationName,
    required this.onRetry,
    required this.onSetStation,
    this.lineId,
  });

  final String? originName;
  final String destinationName;
  final String? lineId;

  final VoidCallback onRetry;

  /// The escape hatch. The rider always knows which station they are standing
  /// on, even when the phone does not.
  ///
  /// NOTE: this implies a manual origin picker that DOES NOT EXIST yet. The
  /// callback is real; what it opens is not built.
  final VoidCallback onSetStation;

  @override
  Widget build(BuildContext context) => _MessageScaffold(
    originName: originName,
    destinationName: destinationName,
    headline: "We can't find you yet",
    body: const _Advice(
      TextSpan(
        text:
            'GPS is slow under a station roof. Move toward a door, or set '
            "your station by hand and we'll take it from there.",
      ),
    ),
    actions: [
      AppButton(
        key: const Key('cannot_locate_retry'),
        label: 'Try again',
        tone: ButtonTone.tint,
        line: context.palette.line(lineId),
        onTap: onRetry,
      ),
      const SizedBox(height: 12),
      AppButton(
        key: const Key('cannot_locate_set_station'),
        label: 'Set my station',
        tone: ButtonTone.quiet,
        onTap: onSetStation,
      ),
    ],
  );
}

/// Screen 3 state C. Background location is refused, so the app cannot do its
/// one job: with the screen off and the phone in a pocket, nothing watches for
/// the stop. The Android 11+ two-step permission trap ends here.
///
/// THE CONSEQUENCE IS THE HEADLINE, not the permission name. The setting names
/// appear in the body, bolded, because that is where they become instructions.
class BackgroundLocationScreen extends StatelessWidget {
  const BackgroundLocationScreen({
    super.key,
    required this.originName,
    required this.destinationName,
    required this.onOpenSettings,
    required this.onStartAnyway,
    this.lineId,
  });

  final String? originName;
  final String destinationName;
  final String? lineId;

  final VoidCallback onOpenSettings;

  /// Deliberately available and deliberately quiet. A rider already on a moving
  /// train cannot always stop to fix settings, and a downgraded ride beats no
  /// ride.
  final VoidCallback onStartAnyway;

  @override
  Widget build(BuildContext context) {
    final strong = TextStyle(
      fontWeight: FontWeight.w700,
      color: context.palette.text,
    );
    return _MessageScaffold(
      originName: originName,
      destinationName: destinationName,
      headline: "We can't wake you with the screen off",
      body: _Advice(
        TextSpan(
          children: [
            const TextSpan(text: 'Location is set to '),
            TextSpan(text: 'While using the app', style: strong),
            const TextSpan(
              text:
                  '. To watch for your stop while the phone is in your '
                  'pocket, we need ',
            ),
            TextSpan(text: 'Allow all the time', style: strong),
            const TextSpan(text: '.'),
          ],
        ),
      ),
      actions: [
        AppButton(
          key: const Key('background_location_settings'),
          label: 'Open settings',
          tone: ButtonTone.tint,
          line: context.palette.line(lineId),
          onTap: onOpenSettings,
        ),
        const SizedBox(height: 12),
        AppButton(
          key: const Key('background_location_start_anyway'),
          label: 'Start anyway',
          tone: ButtonTone.quiet,
          onTap: onStartAnyway,
        ),
      ],
    );
  }
}

/// Screen 3 state D. The ride can start, but something will make it worse.
///
/// NEVER BLOCKS. Earphones and volume are warnings, not gates: a speaker alarm
/// still wakes the rider, and refusing to start over a fixable annoyance would
/// be the worse failure. Audio through earphones is the primary channel on both
/// platforms, though, and a muted phone is a silent alarm with a cause anyone
/// can fix in the ten seconds before they sit down.
///
/// ONLY WHAT IS ACTUALLY WRONG GETS LISTED. If the earphones are in and the
/// volume is up, this state does not exist and the rider never sees a checklist
/// at all. The headline COUNTS the warnings, so it must never be hardcoded.
class PreflightScreen extends StatelessWidget {
  const PreflightScreen({
    super.key,
    required this.originName,
    required this.destinationName,
    required this.steps,
    required this.onStart,
    required this.onRecheck,
    this.recheckState = RecheckState.idle,
    this.lineId,
  });

  final String? originName;
  final String destinationName;
  final String? lineId;

  /// Warnings carry [PrepStatus.active]; the reassuring row that the stop is
  /// being watched carries [PrepStatus.done]. A list of pure bad news would
  /// misrepresent a ride that is about to work.
  final List<PrepStep> steps;

  final VoidCallback onStart;

  /// "I've fixed it, check again". Cheaper than making the rider guess whether
  /// plugging in mid-screen registered.
  final VoidCallback onRecheck;

  /// What the recheck control is currently saying. See [RecheckState].
  final RecheckState recheckState;

  /// How long "Checking…" is held even if the probe answers instantly.
  ///
  /// 500 ms is above the ~100 ms at which a change reads as instantaneous and
  /// well under the 1 s where a rider starts wondering whether it hung. It is
  /// not a fake delay on the RESULT: the probe has already returned and the
  /// rows are already correct underneath. It buys the rider a frame they can
  /// actually perceive.
  static const recheckMinimum = Duration(milliseconds: 500);

  /// How long "No change yet" stays before the control returns to idle.
  static const recheckSettle = Duration(milliseconds: 1600);

  int get _warningCount =>
      steps.where((s) => s.status == PrepStatus.active).length;

  /// Counted, never hardcoded. The frame said "Two things" because it happened
  /// to draw two; one earphone warning alone must not say "Two".
  static String headlineFor(int warnings) => switch (warnings) {
    0 => 'Before you doze off',
    1 => 'One thing before you doze off',
    2 => 'Two things before you doze off',
    3 => 'Three things before you doze off',
    _ => '$warnings things before you doze off',
  };

  @override
  Widget build(BuildContext context) {
    final color = context.palette.line(lineId);
    return _MessageScaffold(
      originName: originName,
      destinationName: destinationName,
      headline: headlineFor(_warningCount),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, step) in steps.indexed)
            _StepRow(
              step: step,
              color: color,
              above: i > 0,
              below: i < steps.length - 1,
            ),
        ],
      ),
      actions: [
        // The solid one: this is the last press before the ride.
        AppButton(
          key: const Key('preflight_start'),
          label: 'Start the ride',
          line: color,
          onTap: onStart,
        ),
        // Crossfades between its three labels. Refuses a second press while it
        // is working or reporting: a control that can be pressed during its own
        // answer invites the rider to press it again and see nothing.
        // Takes no second press while it is answering the first.
        QuietAction(
          key: const Key('preflight_recheck'),
          label: recheckState.label,
          onTap: recheckState == RecheckState.idle ? onRecheck : null,
        ),
      ],
    );
  }
}

/// What "I've fixed it, check again" is saying right now.
///
/// THE PROBE IS TOO FAST TO SEE, which is the whole problem. Reading the
/// earphone route and the system volume takes milliseconds, so a correct answer
/// arrives before the rider's finger is off the glass. If nothing changed, the
/// screen is byte-identical to the one they were looking at, and the only
/// reasonable conclusion is that the button is broken. Reported on device
/// 11 Aug 2026: "there's no refresh/delay or something to know if it works as
/// the screen remains stale which is Bad UX".
///
/// So the states below are not decoration. They are the answer.
enum RecheckState {
  idle("I've fixed it, check again"),

  /// Held for [PreflightScreen.recheckMinimum] even when the probe returns
  /// sooner, because a state that flashes for 4 ms did not happen as far as the
  /// rider is concerned.
  checking('Checking…'),

  /// The probe ran and the answer is the same. Says so, rather than returning
  /// silently to a screen that looks untouched. Factual, not scolding: the
  /// rider may have turned up the ringer rather than the media volume, which is
  /// exactly the mistake this app has to help with on iOS.
  unchanged('No change yet');

  const RecheckState(this.label);

  final String label;
}

/// What a step is doing right now.
enum PrepStatus {
  /// Finished, or fine.
  done,

  /// Wrong, and worth a look before the rider dozes off.
  active,
}

class PrepStep {
  const PrepStep({required this.label, this.detail, required this.status});

  final String label;

  /// The quiet second line. Used to set an expectation the rider would
  /// otherwise have to guess at, e.g. that a fix is slow indoors.
  final String? detail;

  final PrepStatus status;
}

/// The ride at the top, one sentence and its reasons under it, the actions in
/// the thumb zone. Shared by every state that has something to say.
class _MessageScaffold extends StatelessWidget {
  const _MessageScaffold({
    required this.originName,
    required this.destinationName,
    required this.headline,
    required this.body,
    required this.actions,
  });

  final String? originName;
  final String destinationName;
  final String headline;
  final Widget body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Scrolls when the words outgrow a small phone. The actions stay
            // outside it, always reachable.
            Expanded(
              child: FillOrScroll(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _RouteTitle(
                      originName: originName,
                      destinationName: destinationName,
                    ),
                    const SizedBox(height: 4),
                    // THE CONTRACT the rider is about to trust with their
                    // sleep, and the last chance to catch a wrong pick.
                    Text(
                      "We'll wake you up before $destinationName.",
                      style: TextStyle(
                        fontSize: TypeScale.label,
                        height: 1.28,
                        fontWeight: FontWeight.w600,
                        color: context.palette.textSoft,
                      ),
                    ),
                    const SizedBox(height: 40),
                    _Headline(headline),
                    const SizedBox(height: 16),
                    body,
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            ...actions,
          ],
        ),
      ),
    ),
  );
}

class _Headline extends StatelessWidget {
  const _Headline(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => BalancedText(
    text,
    style: TextStyle(
      fontSize: TypeScale.display,
      height: 1.12,
      fontWeight: FontWeight.w600,
      color: context.palette.text,
    ),
  );
}

class _Advice extends StatelessWidget {
  const _Advice(this.text);

  final TextSpan text;

  @override
  Widget build(BuildContext context) => Text.rich(
    text,
    style: TextStyle(
      fontSize: 17.5,
      height: 1.35,
      fontWeight: FontWeight.w600,
      color: context.palette.textSoft,
    ),
  );
}

/// "Thane → Kalyan", or "To Kalyan" while there is no origin to name.
class _RouteTitle extends StatelessWidget {
  const _RouteTitle({required this.originName, required this.destinationName});

  final String? originName;
  final String destinationName;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Text.rich(
      TextSpan(
        children: [
          if (originName == null)
            const TextSpan(text: 'To ')
          else ...[
            TextSpan(text: originName),
            // Arrow, never a dash, per the project copy rule.
            TextSpan(
              text: ' → ',
              style: TextStyle(color: palette.textFaint),
            ),
          ],
          TextSpan(text: destinationName),
        ],
      ),
      style: TextStyle(
        fontSize: TypeScale.title,
        height: 1.25,
        fontWeight: FontWeight.w600,
        color: palette.text,
      ),
    );
  }
}

/// One warning, or the stop being watched, on a line down the page.
class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.step,
    required this.color,
    required this.above,
    required this.below,
  });

  final PrepStep step;
  final Color color;
  final bool above;
  final bool below;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return CustomPaint(
      painter: MarkPainter(
        step.status == PrepStatus.done ? StepMark.done : StepMark.look,
        color: color,
        palette: palette,
        centre: Offset(13, 11 * scale + 1),
        above: above,
        below: below,
      ),
      child: Padding(
        padding: EdgeInsets.only(left: 44, bottom: below ? 24 : 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              step.label,
              style: TextStyle(
                fontSize: TypeScale.stop,
                height: 1.25,
                fontWeight: FontWeight.w600,
                color: palette.text,
              ),
            ),
            if (step.detail case final detail?)
              Text(
                detail,
                style: TextStyle(
                  fontSize: TypeScale.small,
                  height: 1.3,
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
