import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/app_icon.dart';
import '../widgets/balanced_text.dart';
import '../widgets/clear_of_clock.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/rail_row.dart';
import '../widgets/rail_stop.dart';
import '../widgets/station_line.dart';
import '../widgets/station_name.dart';
import '../widgets/swap.dart';
import '../widgets/settle_size.dart';

/// Screen 5, Arrival. The last thing a ride shows.
///
/// Frame approved 30 Jul 2026, and it draws ONE of the two states this screen
/// actually has. The second was found by reading WindDown rather than the frame,
/// which is the fifth time that check has caught something.
///
/// THE COUNTDOWN DOES NOT START ON ARRIVAL. WindDown arms when the destination
/// arrival is announced, and only starts counting after two walking-speed fixes
/// more than 150 m from where the train stopped. On the 18 Jul Kalyan log that
/// was about six minutes after the doors opened, stairs pauses included. So the
/// headline is on screen long before the ring has any time to show.
///
/// THE TWO STATES COLLAPSE FROM THREE. "Arrived, waiting for you to leave" and
/// "disarmed, auto-off is never coming" (the rider got back on, or the train
/// pulled out with them aboard) are indistinguishable to a rider: no countdown,
/// and the only way out is ending it yourself. They differ only in WHY, which
/// the rider does not care about. So [autoEndAt] being null covers both.
///
/// END NOW MEANS TWO DIFFERENT THINGS, and the caller owns the difference.
/// WindDown.endNow() early-returns unless the countdown is running, so in the
/// no-countdown state it would be a dead button. There it has to run the normal
/// ride teardown instead. This screen just reports the press; [onEndNow] is
/// wired to the right path by whoever shows the screen.
/// The rider was carried past their stop. Everything the screen needs to send
/// them back.
class MissedStop {
  const MissedStop({
    required this.stopName,
    required this.onRideBack,
    this.towardsName,
    this.passedAt,
  });

  /// The stop they picked, one station behind them.
  final String stopName;

  /// The name on the train that takes them back.
  final String? towardsName;
  final DateTime? passedAt;

  /// Ends this ride and starts one to [stopName].
  final VoidCallback onRideBack;
}

class ArrivalScreen extends StatefulWidget {
  const ArrivalScreen({
    super.key,
    required this.destinationName,
    required this.summaryLine,
    required this.onEndNow,
    this.alarmLine,
    this.autoEndAt,
    this.lineId,
    this.window = const Duration(seconds: 60),
    this.onExtend,
    this.onSaveRoute,
    this.onDismissSave,
    this.missed,
    this.clock = DateTime.now,
  });

  /// Where "now" comes from.
  ///
  /// Injected because this is the house pattern, not because a screen is
  /// special: RideProgress, WakeEscalation and WindDown all take their time as
  /// a parameter, which is what makes six real ride logs replayable. A widget
  /// that reads the wall clock directly cannot be tested at all, since pumping
  /// a test clock forward does not move `DateTime.now()`.
  final DateTime Function() clock;

  /// "Kalyan". The station the rider is standing at, which after an overshoot
  /// is NOT necessarily the destination they picked.
  final String destinationName;

  /// The line the rider came in on, for its colour.
  final String? lineId;

  /// "52 min • 18 stations • Dadar → Kalyan". Composed by the caller because
  /// the pieces come from the ride record, not from this screen.
  final String summaryLine;

  /// "Woken at Kalwa", under the summary. Null when the alarm never rang.
  final String? alarmLine;

  /// When Travel Mode ends by itself, or null when nothing is counting.
  ///
  /// NULL IS THE FIRST STATE AND THE LONGER ONE. See the class comment.
  final DateTime? autoEndAt;

  /// The full countdown window, which is what the ring's arc is a fraction of.
  /// 60 s normally; WindDown.extension makes it 10 minutes after an Extend.
  final Duration window;

  /// Ends Travel Mode now. See the class comment: this is NOT always
  /// WindDown.endNow.
  final VoidCallback onEndNow;

  /// Buys ten more minutes. Null in the no-countdown state, where there is
  /// nothing to extend, and the button is simply absent rather than disabled.
  final VoidCallback? onExtend;

  /// The rider named this route: Home, Work or their own word. Null hides the save card,
  /// which is what a route already saved should do.
  final ValueChanged<String>? onSaveRoute;

  /// Set once the rider has been carried past their stop, and it changes what
  /// this screen is for: no longer "you are there" but "get off, and go back".
  final MissedStop? missed;

  /// "Not now", and do not ask again for this ride.
  final VoidCallback? onDismissSave;

  @override
  State<ArrivalScreen> createState() => _ArrivalScreenState();
}

class _ArrivalScreenState extends State<ArrivalScreen> {
  Timer? _tick;

  /// Dismissed for this ride only. Not persisted: "not now" is an answer about
  /// this moment, and a rider who declines once should still be offered the
  /// route the next time they finish it.
  bool _saveDismissed = false;

  /// The label the rider just chose, or null if they have not.
  ///
  /// A tap on Home has to CHANGE something on the screen. Leaving the card sat
  /// there with its two buttons still offered reads as a press that did not
  /// land, and this rider is walking down a platform, not watching for a
  /// database write. The card is replaced by the confirmation, in place, so
  /// nothing below it moves.
  String? _savedAs;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(ArrivalScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  /// The screen owns its own clock, and that is not a second projector.
  ///
  /// It holds no state about the RIDE; it renders a deadline the service gave
  /// it. A countdown that does not count would need something above it to
  /// rebuild every second for no reason, which is worse.
  void _syncTicker() {
    final counting = widget.autoEndAt != null;
    if (counting && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!counting) {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Duration? get _remaining {
    final endsAt = widget.autoEndAt;
    if (endsAt == null) return null;
    final left = endsAt.difference(widget.clock());
    return left.isNegative ? Duration.zero : left;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = palette.line(widget.lineId);
    final remaining = _remaining;
    final missed = widget.missed;
    final showSave = widget.onSaveRoute != null && !_saveDismissed;
    final savedAs = _savedAs;
    final fit = StationFit.of(
      context,
      widget.destinationName,
      width: MediaQuery.sizeOf(context).width - 44 - RailRow.textX,
      largest: TypeScale.station,
    );
    final soft = TextStyle(
      fontSize: TypeScale.label,
      height: 1.45,
      fontWeight: FontWeight.w600,
      color: palette.textSoft,
    );

    return Scaffold(
      body: ClearOfClock(
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The words scroll; everything below them is pinned. End now is
                // what must survive a small phone at a large text size.
                Expanded(
                  child: missed != null
                      ? _missedWords(missed, color, soft)
                      : FillOrScroll(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                height: MediaQuery.paddingOf(context).top + 24,
                                child: RailRow(
                                  below: color,
                                  child: const SizedBox.expand(),
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: RailRow(
                                  below: color,
                                  child: const SizedBox.expand(),
                                ),
                              ),
                              RailRow(
                                below: color,
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 2),
                                  child: Text(
                                    "You've arrived at",
                                    style: TextStyle(
                                      fontSize: TypeScale.title,
                                      height: 1.2,
                                      fontWeight: FontWeight.w600,
                                      color: palette.text,
                                    ),
                                  ),
                                ),
                              ),
                              Stack(
                                children: [
                                  RailRow(
                                    above: color,
                                    centreY: fit.lineHeight / 2,
                                    child: Text(
                                      widget.destinationName,
                                      style: fit.style.copyWith(color: color),
                                    ),
                                  ),
                                  Positioned(
                                    left: RailRow.lineX - 13,
                                    top: fit.lineHeight / 2 - 13,
                                    child: _Tick(size: 26, color: color),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: RailRow.textX,
                                ),
                                child: Text(_summary, style: soft),
                              ),
                              const SizedBox(height: 24),
                              const Spacer(flex: 3),
                              // One place, three states: asking, confirmed, gone. The height
                              // closes up with the words, so the screen settles rather than
                              // jumps. It scrolls with the words, so the keyboard for a typed
                              // name can never push End now off the screen.
                              SettleSize(
                                alignment: Alignment.bottomCenter,
                                child: Swap(
                                  alignment: Alignment.bottomCenter,
                                  child: savedAs != null
                                      ? _SavedConfirmation(
                                          key: const ValueKey('saved'),
                                          label: savedAs,
                                          color: color,
                                        )
                                      : showSave
                                      ? _SaveRoute(
                                          key: const ValueKey('ask'),
                                          color: color,
                                          onSave: (label) {
                                            setState(() => _savedAs = label);
                                            widget.onSaveRoute!(label);
                                          },
                                          onDismiss: () {
                                            setState(
                                              () => _saveDismissed = true,
                                            );
                                            widget.onDismissSave?.call();
                                          },
                                        )
                                      : const SizedBox(
                                          key: ValueKey('gone'),
                                          width: double.infinity,
                                        ),
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
                if (missed != null)
                  AppButton(
                    key: const Key('missed_ride_back'),
                    label: 'Ride back to ${missed.stopName}',
                    icon: AppGlyph.arrow,
                    onTap: missed.onRideBack,
                  ),
                if (remaining != null)
                  _AutoEnd(
                    remaining: remaining,
                    window: widget.window,
                    color: color,
                  )
                else
                  // No clock, because there is no time to show. The line states
                  // the contract instead.
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Text(
                      'Travel Mode stays on until you leave the station.',
                      textAlign: TextAlign.center,
                      style: soft.copyWith(height: 1.3),
                    ),
                  ),
                _Actions(onEndNow: widget.onEndNow, onExtend: widget.onExtend),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _missedWords(MissedStop missed, Color color, TextStyle soft) {
    final palette = context.palette;
    final towards = missed.towardsName;
    final passedAt = missed.passedAt;
    return FillOrScroll(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: MediaQuery.paddingOf(context).top + 24),
          const Spacer(),
          Text(
            'You passed ${missed.stopName}. It is alright.',
            style: soft.copyWith(fontSize: TypeScale.title, height: 1.25),
          ),
          const SizedBox(height: 8),
          Semantics(
            header: true,
            liveRegion: true,
            child: Text.rich(
              TextSpan(
                text: 'Get off here,\nat ',
                children: [
                  TextSpan(
                    text: widget.destinationName,
                    style: TextStyle(color: color),
                  ),
                ],
              ),
              style: TextStyle(
                fontSize: TypeScale.headline,
                height: 1.12,
                letterSpacing: -0.5,
                fontWeight: FontWeight.w700,
                color: palette.text,
              ),
            ),
          ),
          const SizedBox(height: 18),
          RailStop(
            name: missed.stopName,
            aside: 'Your stop',
            time: passedAt == null ? null : clockWords(context, passedAt),
            color: color,
            below: color,
          ),
          EveryMinute(
            builder: (context, now) => RailStop(
              name: 'You are here',
              time: clockWords(context, now),
              mark: RailMark.now,
              color: color,
              above: color,
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
            decoration: BoxDecoration(
              color: palette.well,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Always one: the app watches the first station after the stop.
                Text(
                  '${missed.stopName} is 1 station back',
                  style: TextStyle(
                    fontSize: TypeScale.button,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
                if (towards != null) ...[
                  const SizedBox(height: 3),
                  Text('Take a slow train towards $towards.', style: soft),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
          const Spacer(flex: 2),
        ],
      ),
    );
  }

  /// How long and how many on one line, from where to where on the next.
  String get _summary {
    final at = widget.summaryLine.lastIndexOf(' • ');
    final ride = at < 0
        ? widget.summaryLine
        : widget.summaryLine.replaceRange(at, at + 3, '\n');
    return [ride, ?widget.alarmLine].join('\n');
  }
}

/// A tick on a disc: you are there, or it is saved.
class _Tick extends StatelessWidget {
  const _Tick({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    child: AppIcon(
      AppGlyph.check,
      size: size * 0.66,
      weight: 3,
      color: context.palette.onFill,
    ),
  );
}

/// The time left before Travel Mode ends by itself.
class _AutoEnd extends StatelessWidget {
  const _AutoEnd({
    required this.remaining,
    required this.window,
    required this.color,
  });

  final Duration remaining;
  final Duration window;
  final Color color;

  String get _label {
    // Rounded UP: "0:00" while the ride is still running would be wrong.
    final total = (remaining.inMilliseconds / 1000).ceil();
    final seconds = (total % 60).toString().padLeft(2, '0');
    return '${total ~/ 60}:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final windowMs = window.inMilliseconds;
    final share = windowMs <= 0
        ? 0.0
        : (remaining.inMilliseconds / windowMs).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 14, 0, 16),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  'auto end',
                  style: TextStyle(
                    fontSize: TypeScale.label,
                    fontWeight: FontWeight.w600,
                    color: palette.textSoft,
                  ),
                ),
              ),
              Text(
                _label,
                style: TextStyle(
                  fontSize: TypeScale.title,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: palette.text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Linear, and exactly one second long, so the bar glides between
          // ticks. Constant motion is the one case where linear is right. Its
          // own layer, because it never stops while the clock runs.
          RepaintBoundary(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: share, end: share),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(seconds: 1),
              builder: (context, share, _) => CustomPaint(
                size: const Size(double.infinity, 4),
                painter: _BarPainter(share, color, palette.quietFill),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  const _BarPainter(this.share, this.color, this.track);

  final double share;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    void bar(double width, Color color) => canvas.drawRRect(
      RRect.fromLTRBR(0, 0, width, size.height, const Radius.circular(2)),
      Paint()..color = color,
    );
    bar(size.width, track);
    if (share > 0) bar(size.width * share, color);
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.share != share || old.color != color || old.track != track;
}

class _SaveRoute extends StatefulWidget {
  const _SaveRoute({
    super.key,
    required this.color,
    required this.onSave,
    required this.onDismiss,
  });

  final Color color;
  final ValueChanged<String> onSave;
  final VoidCallback onDismiss;

  @override
  State<_SaveRoute> createState() => _SaveRouteState();
}

class _SaveRouteState extends State<_SaveRoute> {
  /// The rider is typing a name of their own.
  bool _naming = false;
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _saveOwn() {
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.isNotEmpty) widget.onSave(name);
  }

  Widget _choice(String label, {String? id, VoidCallback? onTap}) => AppButton(
    key: Key('save_route_${id ?? label.toLowerCase()}'),
    label: label,
    tone: ButtonTone.tint,
    height: 50,
    onTap: onTap ?? () => widget.onSave(label),
  );

  Widget _ownName(Palette palette) {
    const style = TextStyle(
      fontSize: TypeScale.row,
      fontWeight: FontWeight.w600,
    );
    final rule = UnderlineInputBorder(
      borderSide: BorderSide(color: palette.text, width: 1.5),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: TextField(
            key: const Key('save_route_name'),
            controller: _name,
            autofocus: true,
            // As long as fits beside a station on Home.
            maxLength: 16,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _saveOwn(),
            cursorColor: palette.text,
            style: style.copyWith(color: palette.text),
            decoration: InputDecoration(
              hintText: 'College, Gym, Mum',
              hintStyle: style.copyWith(color: palette.textFaint),
              counterText: '',
              filled: false,
              border: rule,
              enabledBorder: rule,
              focusedBorder: rule,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
            ),
          ),
        ),
        const SizedBox(width: 12),
        SmallButton(
          key: const Key('save_route_own'),
          label: 'Save',
          onTap: _saveOwn,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.6;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Save this route?',
            style: TextStyle(
              fontSize: TypeScale.stop,
              fontWeight: FontWeight.w600,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'One tap next time.',
            style: TextStyle(
              fontSize: TypeScale.small,
              fontWeight: FontWeight.w600,
              color: palette.textSoft,
            ),
          ),
          const SizedBox(height: 12),
          if (_naming)
            _ownName(palette)
          else
            Flex(
              // Three across cut the words in half at the largest text sizes.
              direction: stacked ? Axis.vertical : Axis.horizontal,
              crossAxisAlignment: stacked
                  ? CrossAxisAlignment.stretch
                  : CrossAxisAlignment.center,
              spacing: 10,
              children: [
                for (final choice in [
                  _choice('Home'),
                  _choice('Work'),
                  _choice(
                    'Other',
                    id: 'other',
                    onTap: () => setState(() => _naming = true),
                  ),
                ])
                  stacked ? choice : Expanded(child: choice),
              ],
            ),
          QuietAction(
            key: const Key('save_route_not_now'),
            label: 'Not now',
            onTap: widget.onDismiss,
          ),
        ],
      ),
    );
  }
}

class _SavedConfirmation extends StatelessWidget {
  const _SavedConfirmation({
    super.key,
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final edge = BorderSide(color: palette.hairline);
    return Container(
      key: const Key('save_route_confirmation'),
      decoration: BoxDecoration(
        border: Border(top: edge, bottom: edge),
      ),
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          _Tick(size: 24, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: BalancedText(
              'Saved as $label. One tap from home next time.',
              margins: 80,
              style: TextStyle(
                fontSize: TypeScale.body,
                height: 1.25,
                fontWeight: FontWeight.w600,
                color: palette.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({required this.onEndNow, required this.onExtend});

  final VoidCallback onEndNow;
  final VoidCallback? onExtend;

  @override
  Widget build(BuildContext context) {
    // NO HOLD TO CONFIRM, unlike Travel Mode's End journey. The rider has
    // arrived and is holding the phone, so a hold would guard nothing.
    final endNow = AppButton(
      key: const Key('arrival_end_now'),
      label: 'End now',
      tone: ButtonTone.end,
      onTap: onEndNow,
    );
    final extend = onExtend;
    if (extend == null) return endNow;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: endNow),
          const SizedBox(width: 12),
          Expanded(
            child: AppButton(
              key: const Key('arrival_extend'),
              label: 'Extend 10 min',
              tone: ButtonTone.quiet,
              onTap: extend,
            ),
          ),
        ],
      ),
    );
  }
}
