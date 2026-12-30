import 'dart:math' as math;

import '../models/app_settings.dart';
import '../models/journey.dart';
import '../models/station.dart';
import 'announcement_templates.dart';
import 'ride_progress.dart';
import 'spoken_copy.dart';

/// One thing the platform shell must do right now: speak, sound or silence
/// the alarm tone, buzz, or give the ladder up entirely. Sealed so the W3
/// shell's switch over actions stays exhaustive.
sealed class WakeAction {
  const WakeAction();
}

class Speak extends WakeAction {
  const Speak(this.text, {this.whenNoEarphoneAck});
  final String text;

  /// The same line for a phone where the earphone tap cannot reach us, or
  /// null when [text] makes no earphone promise. Only the check-in has one.
  /// The service chooses, because only it hears the iPhone's session answer;
  /// see check_in_choice.dart.
  final String? whenNoEarphoneAck;
}

/// Ensure the looping alarm tone is playing at [volume]. Idempotent on the
/// shell side by design: restart the loop if something killed it (the iOS
/// shared-session lesson from W1), else just set the volume.
class Tone extends WakeAction {
  const Tone(this.volume);
  final double volume;
}

class StopTone extends WakeAction {
  const StopTone();
}

/// The ladder reached its ceiling unacknowledged: one station past the
/// critical one, the recovery alight point, where RideProgress's overshoot
/// announcement takes over. Escalating further would just be noise chasing
/// a rider who is getting off anyway (locked decision 7).
class HardStop extends WakeAction {
  const HardStop();
}

/// Something the ride log should record, with no sound attached.
///
/// Patterned on `PulseNote`. The engine is platform-free and owns no logger,
/// but a decision NOT to alarm is exactly the kind of silence that looks
/// identical to a working ride unless something writes it down. See
/// [WakeEscalation.maxDeadReckonCoast], whose whole purpose is to withhold a
/// ladder, and which would otherwise withhold it invisibly.
class WakeNote extends WakeAction {
  const WakeNote(this.message);
  final String message;
}

/// Buzz insistently. Honoured on BOTH platforms since 12 Aug 2026
/// (`docs/adr/0003`); the iOS shell used to ignore it.
///
/// The action stays shapeless on purpose. Android controls duration and
/// pattern, iOS has one fixed buzz and can vary only count and cadence, and
/// this engine is platform-free: it says "buzz insistently" and
/// [WakeAlertOutput] decides what that means on the hardware it is holding.
class Vibrate extends WakeAction {
  const Vibrate();
}

/// One sentence a fix can say about where the train is, and how many usable
/// fixes have said it in a row.
///
/// A CLAIM IS EVIDENCE, AND EVIDENCE DECAYS. It carries the time of the fix
/// that last made it, and a fix arriving more than [within] later starts the
/// count over rather than joining it. Without that a count is not a sequence:
/// two fixes eleven minutes apart would read as agreement, and the 5 Sep
/// Kalyan blackout was eleven minutes long.
///
/// The type exists because there are two of these and each carries three
/// pieces of state. Held as loose fields they were six, updated in two places
/// and reset in three, and applying the decay to one and forgetting it on the
/// other would have been a silent, ride-only bug.
class _Claim {
  _Claim({required this.agreeingFixes, required this.within});

  /// How many fixes in a row must make this claim before it is believed.
  final int agreeingFixes;

  /// How long one fix stays evidence for the next one to build on.
  final Duration within;

  int _fixes = 0;
  DateTime? _lastAt;

  /// How many usable fixes in a row have made this claim.
  int get fixes => _fixes;

  bool get corroborated => _fixes >= agreeingFixes;

  /// Record one usable fix. [holds] is whether THIS fix makes the claim; a
  /// fix that does not make it contradicts what was held.
  void record({required bool holds, required DateTime now}) {
    if (!holds) {
      reset();
      return;
    }
    final last = _lastAt;
    _fixes = last == null || now.difference(last) > within ? 1 : _fixes + 1;
    _lastAt = now;
  }

  void reset() {
    _fixes = 0;
    _lastAt = null;
  }
}

/// Pure, platform-free decision engine for the wake escalation ladder.
///
/// Sibling of [RideProgress]: time is passed in rather than read from a
/// clock, so every transition is testable and the class carries no platform
/// risk. It consumes the announcements RideProgress emits (so the two
/// engines always agree on where the train is), decides when to ask the
/// rider to prove they are awake, and escalates while they stay silent.
class WakeEscalation {
  WakeEscalation({
    required this.chain,
    required this.interchangeStationIds,
    required this.destinationStationId,
    this.walkInterchangeStationIds = const {},
    this.language = AppLanguage.english,
  });

  /// Build the engine from the journey it runs for. The critical stations are
  /// exactly what the journey already knows: the interchanges THIS route
  /// requires, then the destination (locked decision 6), in the chain order
  /// the planner emits. See [WindDown.forJourney] for why this is a factory.
  factory WakeEscalation.forJourney(
    Journey journey, {
    AppLanguage language = AppLanguage.english,
  }) => WakeEscalation(
    language: language,
    chain: journey.chain,
    interchangeStationIds: [
      for (final interchange in journey.interchanges) interchange.stationId,
    ],
    destinationStationId: journey.destinationStationId,
    walkInterchangeStationIds: {
      for (final interchange in journey.interchanges)
        if (interchange.walkToStationName != null) interchange.stationId,
    },
  );

  final List<Station> chain;
  final List<String> interchangeStationIds;
  final String destinationStationId;

  /// The interchanges this route reaches ON FOOT, by the station the rider
  /// alights at. Both halves of a walk interchange sit on the chain (the
  /// planner puts them there because the rider passes through each), so the
  /// station immediately after such a target is its OTHER HALF, not a station
  /// past it. At Dadar the two centres are 207 m apart behind 450 m fences, so
  /// a rider standing on the Central platform is already well inside the
  /// Western one: ceilinging there would hard-stop the alarm at the exact
  /// moment the rider still has to get off and cross.
  final Set<String> walkInterchangeStationIds;

  /// What the ladder speaks in. The alarm is the one feature the product
  /// exists for, so its lines go through the same clip-backed templates the
  /// station announcements use: see [WakeLine].
  final AppLanguage language;

  late final SpokenCopy _copy = SpokenCopy(language);

  // Ladder timings from the locked design (decision 7), named so bench
  // tuning is one edit. Same values the W1 spike proved on hardware.
  static const checkInToFirstRung = Duration(seconds: 25);
  static const rungInterval = Duration(seconds: 15);
  static const rungVolumes = [0.3, 0.6, 1.0];

  /// How close, in travel time, the critical station may get before the
  /// check-in fires (decision 5's ETA zone). Sized to fit the whole ladder
  /// ramp ahead of arrival; bench-tuned like the rung timings.
  static const leadTimeS = 90;

  /// Same gate as RideProgress: an accuracy-blackout fix must not feed the
  /// ETA, it would either trigger early or seed a bogus projection.
  static const maxAccuracyM = 150.0;

  /// Below walking pace the distance/speed division explodes into a
  /// meaningless ETA (a train stopped at a signal "arrives" in hours), so
  /// such fixes are skipped rather than misread.
  static const minSpeedMps = 0.5;

  /// How many usable fixes must agree, each inside [maxDeadReckonCoast] of
  /// the one before it, before a fix alone starts a ladder. Named so bench
  /// tuning is one edit, like the rung timings.
  ///
  /// [maxAccuracyM] and [minSpeedMps] gate the QUALITY of one fix, and that
  /// was the whole gate until now. It is not enough, because a fix can be
  /// confidently wrong: `accuracyM` is the OS's own estimate of itself, and a
  /// phone that resolves off the wrong cell tower reports a tight accuracy on
  /// a position kilometres away. Both gates pass and the ladder arms.
  ///
  /// WHAT MADE THIS URGENT is the destination override below. Before it, a
  /// wild fix could only arm the ladder for the target the cursor was already
  /// on, near the end of a leg. Now one fix can JUMP THE CURSOR PAST EVERY
  /// REMAINING CHANGE, during the first leg, and spend the alarm hours early:
  /// the 21 Aug ride is the record of what an early ladder costs, because an
  /// ack resolves the ladder and the real alarm can then never fire.
  ///
  /// TWO is the same rule [RideProgress.onFix] already runs on eliminative
  /// claims, and it was measured on the 18 Jul logs: the one legitimate
  /// catch-up moved 13 s later and the false announcement disappeared. Fixes
  /// are asked for at ~1 Hz, so the cost here is about a second out of
  /// [leadTimeS]'s ninety. A wild fix has to be wrong twice, the same way, in
  /// quick succession, to get through.
  ///
  /// "IN QUICK SUCCESSION" IS HALF THE RULE, and the count alone does not say
  /// it. A count with no clock reads two fixes eleven minutes apart as
  /// agreement, and the 5 Sep Kalyan blackout was eleven minutes long: a wild
  /// fix, a blackout, and a second wild fix off the same wrong tower would
  /// have walked straight through. So a claim also decays, on the same clock
  /// and for the same reason as the dead-reckoning seed it guards, and any
  /// fix that fails the quality gates contradicts it outright.
  static const requiredAgreeingFixes = 2;

  /// How long the dead-reckoning countdown in [onTick] may coast on a single
  /// fix before it stops being evidence.
  ///
  /// THE ETA IS A STRAIGHT LINE OVER ONE INSTANT'S SPEED, and both terms decay
  /// the moment fixes stop. Rail distance exceeds the straight line, and a
  /// train sheds that speed at every station in between. Neither error is
  /// visible to a countdown that just subtracts wall-clock seconds, so the
  /// longer it coasts the more confidently wrong it gets.
  ///
  /// SIZED FROM THE 21 AUG 2026 RIDE, where it ran unbounded. The 3T lost GPS
  /// 15.46 km from Kalyan while doing 21.9 m/s, which seeded a 706 s
  /// countdown. It then coasted 643 s through a 10.7 minute blackout and
  /// started the ladder 10.5 km and 12.6 minutes short of the stop. The rider
  /// was woken near Diva, acked, and THAT ACK RESOLVED KALYAN: the cursor
  /// advanced, so the real alarm could never fire. An early ladder does not
  /// merely annoy, it SPENDS the alarm. That is why this bound is safety, not
  /// polish.
  ///
  /// 180 s still covers what dead reckoning is for, a blackout in the final
  /// approach: it admits any last fix whose own ETA was under 270 s, which is
  /// [leadTimeS] plus the coast. Beyond that the ladder waits for a real
  /// station event, and [WakeNote] says in the log that it did.
  static const maxDeadReckonCoast = Duration(seconds: 180);

  /// How near the critical station a fix must be before its ETA is allowed to
  /// arm a ladder or seed the projection.
  ///
  /// [maxDeadReckonCoast] bounded how LONG a seed may coast. It did not touch
  /// how wrong the seed can be the moment it is taken, and on 14 Sep 2026 that
  /// was the whole bug. The iPhone's last fix before a blackout sat 3198 m from
  /// Rabale doing 22.9 m/s, which is line speed, so the model returned
  /// `3198 / 22.9 = 140 s`. The train took 342 s, because it was about to brake
  /// for a station it stops at. 140 s is comfortably inside the coastable
  /// envelope, so the bound never fired: the ladder armed 343 s early and the
  /// owner noticed from the train.
  ///
  /// MEASURED, not guessed, over all 47 archived ride logs: for every arrival,
  /// every usable fix before it, the ratio of the time the train ACTUALLY took
  /// to what `distance / speed` predicted. The model is not biased, it is
  /// NOISE, and the noise grows with distance. Share of fixes whose ETA was
  /// short by more than half:
  ///
  ///      400-800 m    2.3 %
  ///     800-1200 m    3.6 %
  ///    1200-1600 m    9.4 %
  ///    1600-2000 m   15.2 %
  ///    2000-2600 m   18.3 %
  ///    2600-3400 m   27.6 %
  ///
  /// 1200 m is where that rate triples. Inside it the ETA is worth acting on;
  /// outside it the ETA is a guess wearing a number, and [leadTimeS] of ninety
  /// seconds cannot survive being multiplied by two.
  ///
  /// IT ALSO MATCHES WHAT THE PROJECTION IS FOR, which the coast bound already
  /// says in words: "a blackout in the final approach". A fix 3.2 km out is not
  /// the final approach of anything.
  ///
  /// THE TRADE, stated rather than hidden: GPS that dies further out than this
  /// and never returns now produces NO ladder instead of an early one. That is
  /// deliberate and it is the direction `CLAUDE.md` locks, because an early
  /// ladder does not annoy, it SPENDS the alarm: the rider acks it and the real
  /// alarm can never fire (21 Aug 2026). A missing alarm is a phone with no
  /// idea where it is; a spent alarm is the app taking the rider's stop away.
  static const maxEtaTrustM = 1200.0;

  /// The critical stations (locked decision 6: the rider's destination plus
  /// the interchanges THEIR route requires, nothing else), one ladder each,
  /// armed in chain order. [interchangeStationIds] comes from the planner
  /// already ordered, the same invariant RideProgress trusts of [chain].
  late final List<String> _targets = [
    ...interchangeStationIds,
    destinationStationId,
  ];

  /// Index into [_targets] of the ladder currently armed; past the end once
  /// every critical station has been resolved (acknowledged or ceilinged).
  int _cursor = 0;

  bool _ladderLive = false;
  int _rung = 0;
  DateTime? _nextTransitionAt;

  /// Whether the current blackout has already had its [WakeNote]. Cleared by
  /// the next usable fix, so a ride that blacks out twice says so twice.
  bool _deadReckonAbandoned = false;

  /// Seed for the dead-reckoning timer (decision 5's blackout leg): the ETA
  /// computed at the last usable fix and when that fix landed, so [onTick]
  /// can keep counting down after fixes stop arriving.
  DateTime? _lastFixAt;
  double? _lastEtaS;

  /// Whether the fix that set [_lastEtaS] was inside [maxEtaTrustM] of the
  /// target. A seed taken further out still counts as a fix for blackout
  /// reporting, but its countdown may not arm a ladder on its own.
  bool _seedWithinApproach = false;

  /// The two claims a fix can make, each counted on its own.
  ///
  /// Two, not one, because they are different sentences about different
  /// stations: "the target the plan is waiting for is close" and "the stop is
  /// closer than that target". A fix can make both, and a shared counter would
  /// let them reset each other on alternate fixes so neither ever agreed.
  ///
  /// [_claimCursor] is what ties them to a leg of the journey. When the cursor
  /// moves, the ladder they were evidence for is resolved or skipped, and the
  /// next target must be proved from scratch.
  final _targetClaim = _Claim(
    agreeingFixes: requiredAgreeingFixes,
    within: maxDeadReckonCoast,
  );
  final _stopClaim = _Claim(
    agreeingFixes: requiredAgreeingFixes,
    within: maxDeadReckonCoast,
  );
  int _claimCursor = -1;

  /// On a call means awake, not asleep (locked decision 8): outputs are
  /// suspended while true, but station events keep being ingested so call
  /// end can re-orient the rider to where the train is NOW.
  bool _inCall = false;

  /// When the suspension began, for the self-resume below.
  DateTime? _suspendedAt;

  /// How long a suspension may run without an ended event before the
  /// engine resumes on its own. iOS does not guarantee the
  /// interruption-ended event (on the 18 Jul ride the Music app seized
  /// the session, no ended ever came, and the ladder stayed dead for the
  /// rest of the ride). The asymmetry picks the timeout's side: a false
  /// resume during a real long call costs an awake rider one ack tap,
  /// while a ladder that never comes back costs a sleeping rider their
  /// stop.
  static const interruptionResumeTimeout = Duration(minutes: 3);

  /// Whether the ladder was mid-flight when the call suspended it, so call
  /// end knows to resume rather than wait for a trigger that already fired.
  bool _suspendedLadder = false;

  /// When the next buzz is due while a call holds the audio.
  ///
  /// Null whenever nothing is buzzing, which is the common case: a rider
  /// taking a call with no ladder live must feel nothing at all.
  DateTime? _nextBuzzAt;

  /// Whether the phone says it is in a call RIGHT NOW. See [onPhoneMode].
  bool _phoneInCall = false;

  /// This suspension was opened by [_startLadder] itself, so [onPhoneMode] is
  /// what ends it. False for every suspension the shell asked for.
  bool _heldByPhone = false;

  /// Chain stations announced while the call was live, in order, for the
  /// hang-up catch-up ("the train passed X and Y").
  final List<String> _passedDuringCall = [];

  /// Whether a ladder is currently asking to be acknowledged. The shell
  /// mirrors this into the native media session (earphone taps route to us
  /// only while true), the UI's "I'm awake" button, and the audio-session
  /// hold that keeps the tone alive on iOS. False while a call suspends
  /// the ladder: mid-call the rider needs none of those.
  bool get isLadderLive => _ladderLive;

  /// Whether the rider is being ASKED to prove they are awake, which is not the
  /// same question as whether a ladder is sounding.
  ///
  /// THE SHELL MUST KEY ITS CONTROLS ON THIS, NOT ON [isLadderLive]. A call
  /// suspends the audio ladder and moves the alarm to vibration, so
  /// [isLadderLive] goes false while the phone is still buzzing in a pocket.
  /// The notification's "I'm awake" button and the wake alert screen are both
  /// built from that flag, so keying them on liveness would take the only
  /// control that answers the alarm away at the exact moment the alarm is
  /// running. Caught in review before it shipped; on a locked phone mid-call an
  /// earphone tap would have been the only way out.
  ///
  /// It also decides whether an ack COUNTS as the rider being woken, which is
  /// how wake success is measured across the beta.
  bool get isAsking => _ladderLive || _nextBuzzAt != null;

  /// Which rung the ladder is on, 1-based, or 0 before it starts.
  ///
  /// Exposed for the wake alert screen, which steps its glow with the sound so
  /// a rider who surfaces mid-ladder can see how long it has been shouting.
  int get rung => _rung;

  /// False once the ladder has reached full volume and is holding there.
  ///
  /// THERE IS NO TOTAL TO SHOW, deliberately: [_rung] keeps incrementing past
  /// [rungVolumes] while the volume holds, and the ladder ends when the rider
  /// answers or the train passes the ceiling, never on a count. The screen
  /// states that contract in words rather than printing "of 3".
  bool get isClimbing => _rung < rungVolumes.length;

  /// The station the ladder is ringing for: the rider's stop, or the station
  /// they change trains at. Null when there is nothing left to wake for.
  String? get targetStationId => _hasTarget ? _targets[_cursor] : null;

  bool get _hasTarget => _cursor < _targets.length;
  int get _targetIndex => chain.indexWhere((s) => s.id == _targets[_cursor]);
  Station get _target => chain[_targetIndex];
  bool get _targetIsDestination => _targets[_cursor] == destinationStationId;

  /// Chain index of the station whose arrival hard-stops the current ladder:
  /// the first station that genuinely means "you have gone too far". Normally
  /// the next one along, but a walk interchange's own other half is skipped
  /// (see [walkInterchangeStationIds]). Negative when there is no target, and
  /// may run past the chain end, which both callers already bounds-check.
  int get _ceilingIndex {
    final targetIndex = _targetIndex;
    if (targetIndex < 0) return -1;
    return targetIndex +
        (walkInterchangeStationIds.contains(_targets[_cursor]) ? 2 : 1);
  }

  /// A station event from RideProgress. The check-in fires when the train
  /// reaches the station one before the critical one (pre-emptive trigger,
  /// locked decision 1).
  List<WakeAction> onStationEvent(Announcement announcement, DateTime now) {
    if (!_hasTarget) return const [];

    // An approach ping means the train is STILL SHORT of the station
    // (outer fence, ~1 km out). Treating it as reached would start ladders
    // early, silence one at the ceiling a minute before the recovery
    // point, and mis-tell hang-up that a mid-call stop was reached. Only
    // arrival/passed/overshoot move the train here; the ETA zone is the
    // honest early signal.
    //
    // ONE EXCEPTION, and it is the whole fix for a one-station journey.
    // The normal trigger below arms on the station BEFORE the target. When
    // the target sits at chain index 1, that station is the ORIGIN, and
    // RideProgress announces the origin on the ride's very first fix, so a
    // Shahad to Ambivli rider had the full ladder climbing the instant they
    // pressed Start. A false alarm is the one thing that teaches a rider to
    // ignore the voice meant to wake them.
    //
    // The target's own approach fence is the only forward-looking station
    // event such a journey has, and it always exists: Journey.approachRadiusM
    // gives 1000 m to the destination and 1200 m to every interchange, which
    // is precisely the set this ladder ever targets. It is not used for
    // longer journeys, where the station before the target is a real station
    // and the original objection stands untouched.
    if (announcement.kind == AnnouncementKind.approach) {
      if (!_inCall &&
          !_ladderLive &&
          _targetIndex == 1 &&
          announcement.stationId == _targets[_cursor]) {
        return _startLadder(now);
      }
      return const [];
    }

    if (_inCall) {
      // Suspended means silent, not deaf: the train keeps moving during
      // the call and hang-up must know what it passed.
      if (chain.any((s) => s.id == announcement.stationId)) {
        _passedDuringCall.add(announcement.stationId);
      }
      return const [];
    }

    final targetIndex = _targetIndex;

    // Ceiling: one station past the critical one hard-stops the ladder,
    // acknowledged or not.
    final ceilingIndex = _ceilingIndex;
    if (_ladderLive &&
        ceilingIndex > 0 &&
        ceilingIndex < chain.length &&
        announcement.stationId == chain[ceilingIndex].id) {
      final toneWasPlaying = _rung >= 1;
      _standDown();
      return [if (toneWasPlaying) const StopTone(), const HardStop()];
    }

    // targetIndex > 1, NOT > 0: at 1 the station before the target is the
    // origin, and that ladder is handled by the approach branch above. See
    // the comment there for why the origin can never be a trigger.
    if (!_ladderLive &&
        targetIndex > 1 &&
        announcement.stationId == chain[targetIndex - 1].id) {
      return _startLadder(now);
    }
    return const [];
  }

  /// Move the cursor past every critical station the train is provably beyond,
  /// given [RideProgress.reachedIndex]. Returns notes for the ride log; it never
  /// makes a sound.
  ///
  /// THE 28 AUG 2026 RIDE IS WHY THIS EXISTS. The OS killed the app between
  /// Prabhadevi and Mahalaxmi, eight minutes after the rider had changed trains
  /// at Dadar. The resumed ride rebuilt this engine from the journey, cursor at
  /// zero, targeting the Dadar change that was already behind the train. The
  /// cursor only ever moved in [_standDown], which needs a LIVE ladder to
  /// resolve, and a ladder for a station the train can never reach again will
  /// never arm. So it stuck there, and CHURCHGATE NEVER RANG. The 3T beside
  /// him, never killed, woke correctly at Marine Lines: the announcements were
  /// perfect on both phones and only the alarm was dead, which is the worst
  /// shape a failure can take in this app.
  ///
  /// This is the same stuck cursor `docs/adr/0004` describes, reached by a far
  /// likelier path. That ADR needed the rider to take a different route. This
  /// needs nothing of the rider at all: the exact planned journey, one OS kill
  /// after a change, and the alarm is gone for the rest of the ride. It matters
  /// more again once the iOS relaunch lifeline can resume a ride WITHOUT the
  /// rider touching the phone, because then nobody is awake to notice.
  ///
  /// It skips at the CEILING, not at the target, so it agrees with the one in
  /// [onStationEvent]: at a walk interchange the rider standing on the near
  /// platform is already inside the far one's fence, and cutting the ladder
  /// there would silence it while they still have a bridge to cross.
  List<WakeAction> localize(int reachedIndex) {
    // A live ladder is the ceiling's business, not this one: it must end with
    // a StopTone and a HardStop, which only [onStationEvent] can give it.
    if (reachedIndex < 0 || _ladderLive || _inCall) return const [];
    final notes = <WakeAction>[];
    while (_hasTarget) {
      // THE STOP IS NEVER SKIPPED, stated here rather than inferred from the
      // chain's shape. Today the chain ends at the destination, so its ceiling
      // falls off the end and the loop would stop anyway. That is a property of
      // the planner, not of this engine, and the day a chain carries a station
      // past the destination this loop would quietly skip the one ladder the
      // app exists for.
      if (_targetIsDestination) break;
      final ceiling = _ceilingIndex;
      if (ceiling <= 0 || ceiling >= chain.length || ceiling > reachedIndex) {
        break;
      }
      notes.add(
        WakeNote(
          'the ${_targets[_cursor]} ladder is behind the train, skipped so the '
          'next critical station can arm',
        ),
      );
      _standDown();
    }
    return notes;
  }

  /// One raw GPS fix. Only ever starts a ladder (the ETA leg of decision
  /// 5's first-of-three trigger, which covers a jumped trigger fence); rung
  /// progression stays [onTick]'s job.
  List<WakeAction> onFix({
    required double lat,
    required double lng,
    required double accuracyM,
    required double speedMps,
    required DateTime now,
  }) {
    if (!_hasTarget || _ladderLive) return const [];

    // A FIX THAT FAILS THE QUALITY GATES CONTRADICTS WHAT IS HELD, rather than
    // being passed over in silence. Skipping it would make "in a row" mean
    // "the next two the gates happen to admit", which is not a sequence at all
    // once the OS starts refusing fixes. The cost when this bites is one more
    // fix, about a second: a train standing at a platform falls under
    // [minSpeedMps] and has to re-agree when it pulls out, which it does long
    // before it is anywhere near the next station.
    if (accuracyM > maxAccuracyM || speedMps < minSpeedMps) {
      _targetClaim.reset();
      _stopClaim.reset();
      return const [];
    }

    // The cursor moving makes every held claim someone else's evidence.
    if (_cursor != _claimCursor) {
      _claimCursor = _cursor;
      _targetClaim.reset();
      _stopClaim.reset();
    }

    final toTargetM = _distanceM(lat, lng, _target.lat, _target.lng);
    final etaS = toTargetM / speedMps;

    // THE CLAIM IS THE COASTABLE ENVELOPE, NOT THE LEAD TIME, because the seed
    // below is a trigger too. A fix whose own ETA is under [leadTimeS] plus
    // [maxDeadReckonCoast] can start a ladder without any further fix at all,
    // by being coasted down to zero in [onTick]. Gating only the direct ETA
    // leg would leave that door open and make this whole gate decorative: the
    // held fix would arm the ladder one tick later anyway.
    final coastableS = leadTimeS + maxDeadReckonCoast.inSeconds;
    _targetClaim.record(holds: etaS <= coastableS, now: now);
    final targetCorroborated = _targetClaim.corroborated;

    // SEEDED ONLY BY A CORROBORATED FIX. A lone fix no longer starts the
    // countdown, so dead reckoning always coasts from a position two fixes in
    // a row agreed on. Withholding the seed also fails SAFE: the older seed
    // keeps ageing, and [maxDeadReckonCoast] abandons it on schedule.
    //
    // Mid-call the seed still updates (silent, not deaf, so hang-up re-syncs
    // against the freshest position), which is why this sits above the call
    // check and the stop claim below does not.
    if (targetCorroborated || etaS > coastableS) {
      _lastFixAt = now;
      _lastEtaS = etaS;
      // WHETHER THIS SEED MAY ARM, recorded with it (14 Sep 2026).
      //
      // The seed itself is still taken at any distance, because [onTick]'s
      // blackout reporting reads [_lastFixAt]: refusing to record it would
      // silence the ride log on exactly the blackouts worth explaining, and
      // the log is how the 14 Sep bug was found in the first place.
      //
      // What the distance decides is narrower and is the actual fix: whether
      // a countdown started from this fix is allowed to arm a ladder with no
      // further evidence. See [maxEtaTrustM].
      _seedWithinApproach = toTargetM <= maxEtaTrustM;
    }
    // A usable fix ends the blackout, so the next one may be reported. This
    // is about fixes ARRIVING, not about the gate, so it sits outside the
    // seed: a ride whose fixes are too sparse to agree is exactly the ride
    // whose second blackout must still reach the log.
    _deadReckonAbandoned = false;

    // No ladder starts into the rider's conversation.
    if (_inCall) return const [];

    // The distance gate sits with the ETA everywhere it is read, not only on
    // the seed: at line speed, ninety seconds of ETA is over two kilometres of
    // track, which is exactly the band [maxEtaTrustM] was measured to exclude.
    if (etaS <= leadTimeS && toTargetM <= maxEtaTrustM) {
      if (!targetCorroborated) {
        return [_holdingNote(_targets[_cursor], _targetClaim.fixes)];
      }
      return _startLadder(now);
    }

    // THE DESTINATION IS NOT NEGOTIABLE, whatever the plan says.
    //
    // Every other guard here trusts the cursor, and the cursor trusts the
    // plan. `docs/adr/0004`: a rider whose plan carries a change and who takes
    // another route never resolves that ladder, so the cursor never reaches
    // their stop and there is no alarm at all. [localize] closes the case
    // where the CHAIN proves the train moved on, but a rider who left the
    // chain entirely gives it nothing to read.
    //
    // So the stop itself is a trigger, independent of the cursor: within lead
    // time of where they asked to be woken, AND closer to it than to whatever
    // the plan is still waiting for, the alarm is theirs. The second half is
    // what stops a change that is merely still ahead from being abandoned.
    if (!_targetIsDestination) {
      final destination = chain.firstWhere(
        (s) => s.id == destinationStationId,
        orElse: () => _target,
      );
      final toDestination = _distanceM(
        lat,
        lng,
        destination.lat,
        destination.lng,
      );
      // A SECOND, INDEPENDENT CLAIM, counted on its own. This branch and the
      // ETA leg above can both be true of one fix (the coastable envelope is
      // wide and the stop can be nearer than the change inside it), so one
      // shared counter would have them resetting each other on alternate
      // fixes and neither would ever reach two.
      // [maxEtaTrustM] applies here hardest of all. This branch can jump the
      // cursor past every remaining change from anywhere on the route, so an
      // ETA it should never have trusted costs the rider every ladder they had
      // left, not just this one.
      final stopClaim =
          toDestination <= maxEtaTrustM &&
          toDestination / speedMps <= leadTimeS &&
          toDestination < toTargetM;
      _stopClaim.record(holds: stopClaim, now: now);
      if (stopClaim) {
        // The gate matters most here: this branch is the one that can jump the
        // cursor past every remaining change, from anywhere on the route.
        if (!_stopClaim.corroborated) {
          return [_holdingNote(destinationStationId, _stopClaim.fixes)];
        }
        _cursor = _targets.length - 1;
        return [
          const WakeNote(
            'the stop is closer than the change the plan is still waiting on, '
            'so the alarm goes to the stop',
          ),
          ..._startLadder(now),
        ];
      }
    }
    return const [];
  }

  /// A ladder withheld for want of a second opinion, in the ride log.
  ///
  /// A decision NOT to alarm is exactly the silence that reads as a working
  /// ride, which is why [WakeNote] exists. Without this line a gated ride and
  /// a broken one look identical in the log, and the 5 Sep ride is the record
  /// of how long an unexplained silence stays an open question.
  WakeNote _holdingNote(String stationId, int fixesSoFar) {
    final wanted = requiredAgreeingFixes - fixesSoFar;
    return WakeNote(
      'a fix puts $stationId inside the lead time, holding for $wanted more '
      '${wanted == 1 ? 'fix' : 'fixes'} to agree',
    );
  }

  ///
  /// [afterCall] is the end of a suspension speaking, by a hang-up or by the
  /// three-minute clock, and it is always LOUD: moving it back to vibration
  /// would let a phone stuck in call mode hold the alarm quiet for ever.
  List<WakeAction> _startLadder(DateTime now, {bool afterCall = false}) {
    // The claims are spent the moment a ladder is live. Nothing may inherit
    // them: the next target must earn its own agreement.
    _targetClaim.reset();
    _stopClaim.reset();
    if (_phoneInCall && !afterCall) {
      _inCall = true;
      _heldByPhone = true;
      _suspendedAt = now;
      _suspendedLadder = true;
      _passedDuringCall.clear();
      _nextBuzzAt = now.add(rungInterval);
      return const [
        WakeNote('WAKE starts on vibration: the phone is already in a call.'),
        Vibrate(),
      ];
    }
    _ladderLive = true;
    _rung = 0;
    _nextTransitionAt = now.add(checkInToFirstRung);
    return [Speak(_checkInText(), whenNoEarphoneAck: _checkInScreenText())];
  }

  String _checkInText() =>
      (_targetIsDestination ? WakeLine.checkIn : WakeLine.checkInChange).render(
        _target.nameIn(language),
        language: language,
      );

  String _checkInScreenText() =>
      (_targetIsDestination
              ? WakeLine.checkInScreen
              : WakeLine.checkInChangeScreen)
          .render(_target.nameIn(language), language: language);

  // The doubled "Wake up!" is owner-approved aggressive copy. It lives in
  // announcement_templates.dart with the station lines, because the same
  // wording is what tool/build_clip_pack.py cut the wake clips from and a
  // hand-kept copy here is exactly the drift that file exists to stop.
  String _firmText() =>
      (_targetIsDestination ? WakeLine.wakeUpStop : WakeLine.wakeUpChange)
          .render(_target.nameIn(language), language: language);

  /// Resolves the current target and arms the next one. Every ladder ends
  /// here, whichever way it ends.
  void _standDown() {
    _cursor++;
    _ladderLive = false;
    _rung = 0;
    _nextTransitionAt = null;
    // Nothing may keep buzzing past a stand-down, and a ladder answered during
    // a call must not come back when the rider hangs up.
    _nextBuzzAt = null;
    _suspendedLadder = false;
    // An ETA computed against the old target must not count down toward
    // the next one.
    _lastFixAt = null;
    _lastEtaS = null;
    _seedWithinApproach = false;
  }

  /// Great-circle distance in metres between two lat/lng points (haversine).
  /// Duplicated from RideProgress on purpose: each engine stays a
  /// self-contained pure module, the shape both already take.
  static double _distanceM(double lat1, double lng1, double lat2, double lng2) {
    const earthRadiusM = 6371000.0;
    final dLat = _toRad(lat2 - lat1);
    final dLng = _toRad(lng2 - lng1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_toRad(lat1)) *
            math.cos(_toRad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return earthRadiusM * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  static double _toRad(double deg) => deg * math.pi / 180.0;

  /// A phone call started or ended (the shell listens to the audio-session
  /// interruption stream). Starting one silences and freezes a live ladder.
  ///
  /// ALSO THE RIDER'S OWN WAKE TOGGLE since 12 Aug 2026, which suspends through
  /// this same door because it wants exactly the same behaviour: silent but not
  /// deaf, still tracking what the train passes, re-orienting on the way back.
  /// What it does not want is the catch-up, which is what [catchUp] is for.
  ///
  /// [catchUp] false means RESUME FOR WHAT IS AHEAD, and say nothing about what
  /// went by. Two reasons, and the second is the real one:
  ///
  ///   - The copy would lie. Every catch-up line in [SpokenCopy] opens "While
  ///     you were on your call", and a rider who switched off their own alarm
  ///     was not on a call.
  ///   - The semantics differ. A call is an interruption that happened TO the
  ///     rider, so the app owes them what they missed. Switching the alarm off
  ///     is a decision they made, and re-arming it is a decision about the rest
  ///     of the journey rather than a request for a report. If they slept past
  ///     their stop with it off, RideProgress's overshoot announcement still
  ///     speaks, in all three languages, untouched by any of this.
  List<WakeAction> onCallStateChanged({
    required bool inCall,
    required DateTime now,
    bool catchUp = true,
    bool byRider = false,
  }) {
    // The shell is in charge of this suspension from here on.
    _heldByPhone = false;
    if (inCall) {
      if (_inCall) {
        final byRiderUntilNow = _suspendedAt == null;
        // The same silence, held by somebody else now: the rider switched the
        // alarm off during a call, or back on during one.
        _suspendedAt = byRider ? null : now;
        _nextBuzzAt = !byRider && _suspendedLadder
            ? now.add(rungInterval)
            : null;
        // Back on is a decision about what is AHEAD, like every other re-arm.
        if (!byRider && byRiderUntilNow) _passedDuringCall.clear();
        return const [];
      }
      _inCall = true;
      // NULL WHEN THE RIDER DID IT, and that is what stops [onTick] from
      // resuming by the clock. Until 29 Dec 2026 a rider who switched the
      // alarm off had it back three minutes later, opening with "While you
      // were on your call".
      _suspendedAt = byRider ? null : now;
      _suspendedLadder = _ladderLive;
      _passedDuringCall.clear();
      final toneWasPlaying = _ladderLive && _rung >= 1;
      final wasLive = _ladderLive;
      _ladderLive = false;
      _rung = 0;
      _nextTransitionAt = null;
      // THE ALARM MOVES CHANNEL, IT DOES NOT GO OUT.
      //
      // "On a call means awake" is right about AUDIO and wrong about the whole
      // phone. On 5 Sep 2026 a tester's ladder for the Kurla change went live,
      // a call arrived 25 seconds later at rung 0, three seconds before the
      // first tone was due, and the ladder stood down in silence. He missed the
      // interchange and only learned of it from the post-call catch-up three
      // minutes later.
      //
      // Vibration does not collide with a call, and `docs/adr/0003` measured an
      // iPhone buzzing 7 of 7 times from a locked pocket, so it is a real
      // channel on both platforms. Gated on the ladder having been LIVE, never
      // on the call: a rider phoning a friend mid-journey with no alarm running
      // must feel nothing.
      //
      // AND NEVER FOR THE RIDER'S OWN SWITCH. Off means off, and a phone that
      // goes on buzzing after it says the opposite.
      final buzzes = wasLive && !byRider;
      _nextBuzzAt = buzzes ? now.add(rungInterval) : null;
      return [
        if (toneWasPlaying) const StopTone(),
        if (buzzes) const Vibrate(),
      ];
    }
    if (!_inCall) return const [];
    _inCall = false;
    _suspendedAt = null;
    // The call is over, so the audio channel is back and the buzz stops being
    // the whole alarm. Every branch below decides what sounds next.
    _nextBuzzAt = null;
    // Forgetting what went by is the whole of "no catch-up": every branch
    // below reads this list, so clearing it here makes the firm-rung path and
    // the spoken catch-up disappear together, which is correct. A rider
    // re-arming gets the ordinary ladder for the stops still ahead.
    if (!catchUp) _passedDuringCall.clear();

    // EVERY ALARM OF THIS RIDE IS ALREADY ANSWERED, so there is nothing to
    // catch up on. Everything below reads the target under the cursor, and
    // with none left that threw a RangeError inside the service (29 Dec 2026):
    // answer the last alarm, take a call, hang up.
    if (!_hasTarget) {
      _suspendedLadder = false;
      _passedDuringCall.clear();
      return const [];
    }

    final targetIndex = _targetIndex;

    // The stop itself went by during the call: no lead is left to be
    // gentle with, so skip the ramp and open at a firm rung (decision 8's
    // "straight into the firm wake rung"). The ladder stays live at full
    // so silence keeps hammering and an ack stands it down as usual. The
    // copy must not overclaim: if the ceiling also went by, the rider is
    // provably PAST the stop, not at it.
    if (_passedDuringCall.contains(_targets[_cursor])) {
      _ladderLive = true;
      _rung = rungVolumes.length;
      _nextTransitionAt = now.add(rungInterval);
      final ceilingIndex = _ceilingIndex;
      final pastCeiling =
          ceilingIndex > 0 &&
          ceilingIndex < chain.length &&
          _passedDuringCall.contains(chain[ceilingIndex].id);
      return [
        Tone(rungVolumes.last),
        const Vibrate(),
        Speak(
          pastCeiling
              ? _copy.postCallPassedStop(_target.nameIn(language))
              : _copy.postCallReachedStop(_target.nameIn(language)),
        ),
      ];
    }

    // Re-orientation to now, not a history replay (decision 8): if the
    // trigger station went by during the call (or the ladder was already
    // suspended mid-flight), tell the rider what the call swallowed and arm
    // the ladder from hang-up. The catch-up doubles as the check-in.
    final triggerPassedDuringCall =
        targetIndex > 1 &&
        _passedDuringCall.contains(chain[targetIndex - 1].id);
    if (triggerPassedDuringCall || _suspendedLadder) {
      _suspendedLadder = false;
      final actions = _startLadder(now, afterCall: true);
      if (_passedDuringCall.isEmpty) return actions;
      final names = _passedDuringCall
          .map((id) => chain.firstWhere((s) => s.id == id).nameIn(language))
          .toList();
      return [
        Speak(
          _copy.postCallCatchUp(
            stations: _copy.joinNames(names),
            checkIn: _checkInText(),
          ),
        ),
      ];
    }
    return const [];
  }

  /// What the phone itself says about being in a call, asked on every tick.
  ///
  /// ANDROID ONLY, and it exists for the call that was ALREADY RUNNING. The
  /// interruption that reports a call only comes to an app holding the audio,
  /// so a rider who dialled ten minutes before the alarm was invisible, and the
  /// alarm opened over their conversation. This never suspends anything by
  /// itself: it only decides which channel a NEW alarm opens on.
  List<WakeAction> onPhoneMode({required bool inCall, required DateTime now}) {
    _phoneInCall = inCall;
    if (inCall || !_heldByPhone) return const [];
    return onCallStateChanged(inCall: false, now: now);
  }

  /// Any proof of wakefulness: a media-remote tap forwarded by the shell,
  /// or the on-screen I'm-awake button. Stands the ladder down at whatever
  /// stage it is on.
  List<WakeAction> acknowledge(DateTime now) {
    // A ladder buzzing through a call is live to the RIDER even though
    // [_ladderLive] is false, and they can answer it from the notification.
    // Answered is answered: an alarm that outlives its acknowledgement is the
    // 9 Aug 2026 trap, where the rider pressed "I'm awake" 66 times.
    if (!_ladderLive && _nextBuzzAt == null) return const [];
    // The tone only starts at rung 1; an ack still in the check-in window
    // has nothing to silence.
    final toneWasPlaying = _ladderLive && _rung >= 1;
    // NOT A WORD INTO A LIVE CALL. Every other ack path answers out loud, and
    // that is right: the rider has just proved they are awake and deserves to
    // hear it land. Mid-call it would be the app shouting into somebody's
    // conversation, on the same contended session that produced the 21 Aug
    // bug. The buzzing stops, which is the confirmation that matters.
    final confirmAloud = !_inCall;
    _standDown();
    return [
      if (toneWasPlaying) const StopTone(),
      if (confirmAloud) Speak(FixedLine.goodAwake.render(language: language)),
    ];
  }

  /// A clock tick from the shell. Climbs a live, unacknowledged ladder to
  /// its next rung once that rung's time has come.
  List<WakeAction> onTick(DateTime now) {
    if (_inCall) {
      // Self-resume: the ended event this suspension is waiting for may
      // never arrive (see interruptionResumeTimeout). Delivering the
      // synthetic call-end here runs the same catch-up logic a real
      // hang-up gets, firm rung included if the stop went by.
      final suspendedAt = _suspendedAt;
      if (suspendedAt != null &&
          !now.isBefore(suspendedAt.add(interruptionResumeTimeout))) {
        return onCallStateChanged(inCall: false, now: now);
      }
      // The buzz keeps the ladder's own cadence rather than a slower one of
      // its own: the rider is being asked the same question at the same rate,
      // in the only channel the call leaves free. Escalation is still frozen,
      // so no rung climbs and no tone is armed while the call runs.
      final buzzAt = _nextBuzzAt;
      if (buzzAt != null && !now.isBefore(buzzAt)) {
        _nextBuzzAt = buzzAt.add(rungInterval);
        return const [Vibrate()];
      }
      return const [];
    }

    // Dead-reckoning: no ladder yet, but the countdown seeded by the last
    // usable fix keeps running through a blackout. A train that was 200
    // seconds from the stop when GPS died is still arriving.
    //
    // BOUNDED SINCE 21 AUG 2026. The seed is only evidence while it is fresh;
    // see [maxDeadReckonCoast] for the ride that proved what happens when it
    // is not. Past the bound the ladder waits for a real station event, which
    // is what the other two legs of the trigger are for.
    if (!_ladderLive && _hasTarget && _lastFixAt != null) {
      final staleness = now.difference(_lastFixAt!);
      if (staleness > maxDeadReckonCoast) {
        // Once per blackout, on the crossing, not on every tick: this path
        // runs at tick cadence for as long as the fixes stay away, and a line
        // per tick would bury the ride log it is meant to explain.
        if (!_deadReckonAbandoned) {
          _deadReckonAbandoned = true;
          return [
            WakeNote(
              'WAKE dead reckoning abandoned: last usable fix '
              '${staleness.inSeconds}s old, projection no longer trusted. '
              'The ladder now waits for a station event.',
            ),
          ];
        }
        return const [];
      }
      final remainingS = _lastEtaS! - staleness.inSeconds;
      if (remainingS <= leadTimeS && _seedWithinApproach) {
        return _startLadder(now);
      }
    }

    if (!_ladderLive ||
        _nextTransitionAt == null ||
        now.isBefore(_nextTransitionAt!)) {
      return const [];
    }
    _rung++;
    // The next rung is due one interval after this one was SCHEDULED, not
    // after the tick that happened to observe it: a late tick must not let
    // the whole ladder drift later and later.
    _nextTransitionAt = _nextTransitionAt!.add(rungInterval);
    final volume = _rung <= rungVolumes.length
        ? rungVolumes[_rung - 1]
        : rungVolumes.last;
    if (_rung == 1) {
      // THE FIRST BUZZ IS HERE, NOT ON RUNG 2 (13 Oct 2026). It used to wait
      // for rung 2, 40 s after the check-in, and a tester riding on the phone
      // speaker lost the tone in station noise and asked for the vibration to
      // change. A pocket that never hears the tone has only this channel.
      return [Tone(volume), Speak(_firmText()), const Vibrate()];
    }
    return [Tone(volume), const Vibrate()];
  }
}
