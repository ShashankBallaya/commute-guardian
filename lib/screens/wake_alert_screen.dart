import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/clear_of_clock.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/rail_row.dart';
import '../widgets/station_name.dart';

/// The wake alert. The screen the entire product exists to put in front of a
/// sleeping rider.
///
/// Frame drawn 29 Jul 2026. Two things in it were corrected against what the
/// wake engine actually does:
///
/// THE LADDER HAS NO TOTAL. The frame read "rung 2 of 4". WakeEscalation's
/// rungVolumes is [0.3, 0.6, 1.0], three steps, and _rung keeps incrementing
/// past the end while the volume holds at full. The ladder ends when the rider
/// ACKNOWLEDGES or when the train passes the ceiling station, never on a
/// count. Printing "of 4" would promise a sleeping rider that the alarm stops
/// by itself, which is the exact failure this app exists to prevent, so the
/// status line states the contract instead: it keeps getting louder until you
/// answer.
///
/// THE EARPHONE LINE IS A SOMETIMES-TRUE PROMISE, and it is left in
/// deliberately. On iOS, when the alarm has been forced into a ducked session
/// because another app holds audio, we are not the Now Playing owner and the
/// earphone tap goes to the music app instead (see the 24 Jul bench:
/// CannotInterruptOthers, printed 3/3). Threading that state through to the UI
/// was proposed once and called overengineering, correctly: the button below is
/// the affordance that ALWAYS works, and it is the loudest thing on the screen.
/// The earphone line sits under it as a hint, not as the instruction.
class WakeAlertScreen extends StatefulWidget {
  const WakeAlertScreen({
    super.key,
    required this.destinationName,
    required this.onAcknowledge,
    this.lineId,
    this.lastPassedLine,
    this.climbing = true,
    this.rung = 1,
  });

  /// Which rung the ladder is on, 1-based. Drives ONLY the glow's strength.
  ///
  /// The glow escalates with the sound, so a rider who surfaces mid-ladder can
  /// see how long it has been shouting at them without a number that lies about
  /// a total. It steps on rung change and never animates continuously, so it
  /// costs nothing between rungs.
  final int rung;

  /// The line the rider is on, for its colour. Central when it is not known.
  final String? lineId;

  /// The station the rider is being woken FOR.
  final String destinationName;

  /// "I'm awake". The one control, and the one that works in every audio state.
  final VoidCallback onAcknowledge;

  /// "Thakurli passed 19:49", or null when nothing has been passed yet. It is
  /// the rider's proof that the app was awake while they were not.
  final String? lastPassedLine;

  /// False once the ladder has reached full volume and is holding there.
  final bool climbing;

  @override
  State<WakeAlertScreen> createState() => _WakeAlertScreenState();
}

class _WakeAlertScreenState extends State<WakeAlertScreen> {
  /// Raised briefly when the rider tries to back out, to point at the way out.
  bool _nudging = false;

  /// Held so a second back press can cancel the first one's release. A bare
  /// Future.delayed cannot be cancelled, which is why the version before 11 Aug
  /// 2026 had to ignore the second press instead of answering it.
  Timer? _nudgeReset;

  /// What the ladder is actually doing, with no invented total.
  String get statusLine => widget.climbing
      ? 'Getting louder until you answer'
      : 'This will keep sounding until you answer';

  /// BACK IS REFUSED WHILE THE LADDER IS LIVE.
  ///
  /// Backing out would not stop the alarm: the ladder runs in the service and
  /// keeps climbing regardless. So a back press would leave the rider with a
  /// phone still escalating at full volume and the only working ack button gone
  /// from the screen, which is strictly worse than being held here. A
  /// half-asleep hand mashing back is exactly the case this exists for.
  ///
  /// It is not a trap: "I'm awake" is the largest thing on the screen, and back
  /// is ANSWERED rather than swallowed, by nudging that button so the way out
  /// is the thing that moves.
  ///
  /// Back is deliberately NOT treated as an acknowledgement. An accidental back
  /// must never silence an alarm.
  ///
  /// AND IT ANSWERS EVERY PRESS, not just the first of a burst (fixed 11 Aug
  /// 2026, an item the apple-design pass raised and never closed). It used to
  /// early-return while a nudge was already running, so a half-asleep hand
  /// pressing back twice got one answer and then nothing, which is
  /// indistinguishable from the app having frozen, at the moment the rider is
  /// least able to reason about it. The nudge is the ONLY thing saying the
  /// refusal was deliberate, so a refusal that stops explaining itself reads as
  /// a crash. Restarting the timer is what makes the second press visible: the
  /// nudge runs its full length again from the new press rather than finishing
  /// on the old schedule.
  void _refusePop() {
    _nudgeReset?.cancel();
    if (!_nudging) setState(() => _nudging = true);
    _nudgeReset = Timer(const Duration(milliseconds: 260), () {
      if (mounted) setState(() => _nudging = false);
    });
  }

  @override
  void dispose() {
    // A pending nudge outliving the screen would call setState on a dead State.
    // Harmless in release and a red screen in debug, which on THIS screen is the
    // worst possible place to find out.
    _nudgeReset?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _refusePop();
      },
      child: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    final palette = context.palette;
    final color = palette.line(widget.lineId);
    final scaler = MediaQuery.textScalerOf(context);
    final words = TextStyle(
      fontSize: TypeScale.title,
      height: 1.2,
      fontWeight: FontWeight.w600,
      color: palette.text,
    );
    final fit = StationFit.of(
      context,
      widget.destinationName,
      width: MediaQuery.sizeOf(context).width - 44 - RailRow.textX,
      largest: TypeScale.station,
    );
    final passed = widget.lastPassedLine;
    return Scaffold(
      body: ClearOfClock(
        child: SafeArea(
          // The line comes from the top of the phone, as it does on a train map.
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // THE MESSAGE SCROLLS, THE BUTTON NEVER DOES. A long station name
                // at a raised font size takes most of a small phone, and on this
                // screen the ack button is the part that must never be clipped.
                Expanded(
                  child: FillOrScroll(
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
                          flex: 3,
                          child: RailRow(
                            below: color,
                            child: const SizedBox.expand(),
                          ),
                        ),
                        if (passed != null)
                          RailRow(
                            mark: RailMark.stop,
                            color: color,
                            above: color,
                            below: color,
                            centreY: scaler.scale(TypeScale.label) * 0.6,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 38),
                              child: Text(
                                passed,
                                style: TextStyle(
                                  fontSize: TypeScale.label,
                                  height: 1.2,
                                  fontWeight: FontWeight.w600,
                                  color: palette.textSoft,
                                ),
                              ),
                            ),
                          ),
                        Semantics(
                          liveRegion: true,
                          label: 'Wake up. ${widget.destinationName} is next',
                          excludeSemantics: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              RailRow(
                                mark: RailMark.now,
                                color: color,
                                above: color,
                                below: palette.ahead(color),
                                centreY: scaler.scale(TypeScale.title) * 0.6,
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 30),
                                  child: Text('Wake up', style: words),
                                ),
                              ),
                              // THE STATION IS THE LOUD THING. This is read at
                              // arm's length by someone who is not awake yet.
                              RailRow(
                                mark: RailMark.end,
                                color: color,
                                above: palette.ahead(color),
                                centreY: fit.lineHeight / 2,
                                child: Text(
                                  widget.destinationName,
                                  style: fit.style.copyWith(color: color),
                                ),
                              ),
                              RailRow(child: Text('is next', style: words)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        const Spacer(flex: 2),
                      ],
                    ),
                  ),
                ),
                Row(
                  children: [
                    _LevelBars(
                      rung: widget.rung,
                      climbing: widget.climbing,
                      color: color,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        statusLine,
                        style: TextStyle(
                          fontSize: TypeScale.label,
                          height: 1.2,
                          fontWeight: FontWeight.w600,
                          color: palette.textSoft,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // The nudge answers a refused back press: the way out is the
                // thing that moves.
                AnimatedScale(
                  scale: _nudging ? 1.04 : 1,
                  duration: Motion.swap,
                  curve: Motion.easeOut,
                  // THE LINE'S COLOUR, not crimson. Crimson ends a JOURNEY, and
                  // this ends an alarm; the ride carries on afterwards. 88 tall,
                  // because it is hunted for by a fumbling thumb in the dark.
                  child: AppButton(
                    key: const Key('wake_ack'),
                    label: "I'm awake",
                    onTap: widget.onAcknowledge,
                    line: color,
                    height: 88,
                    fontSize: TypeScale.title,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'or press play/pause on your earphones',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: TypeScale.small,
                    fontWeight: FontWeight.w600,
                    color: palette.textSoft,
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

/// How loud the alarm is now, the way a phone draws volume. It steps with the
/// sound and is full when the sound is.
///
/// A LEVEL, NOT A COUNT. There is no number of rungs after which the alarm
/// gives up, so nothing here may read as "3 of 8 used".
class _LevelBars extends StatelessWidget {
  const _LevelBars({
    required this.rung,
    required this.climbing,
    required this.color,
  });

  final int rung;
  final bool climbing;
  final Color color;

  static const _heights = [4.0, 6.0, 8.0, 10.0, 12.0, 14.0, 15.0, 16.0];

  @override
  Widget build(BuildContext context) {
    final lit = climbing
        ? (rung * 3).clamp(2, _heights.length - 1)
        : _heights.length;
    return ExcludeSemantics(
      child: Row(
        key: Key('alarm_level_$lit'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final (i, height) in _heights.indexed)
            AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              curve: Motion.easeOut,
              width: 3,
              height: height,
              margin: EdgeInsets.only(right: i == _heights.length - 1 ? 0 : 3),
              decoration: BoxDecoration(
                color: i < lit ? color : context.palette.textFaint,
                borderRadius: BorderRadius.circular(1.5),
              ),
            ),
        ],
      ),
    );
  }
}
