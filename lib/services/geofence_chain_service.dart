import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:audioplayers/audioplayers.dart' as ap;
import 'package:fl_location/fl_location.dart' as fl;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geofencing_api/geofencing_api.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../data/station_repository.dart';
import '../models/app_settings.dart';
import '../models/journey.dart';
import '../models/station.dart';
import 'analytics.dart';
import 'android_call_watch.dart';
import 'announcement_templates.dart';
import 'audio_queue.dart';
import 'audio_session_idle.dart';
import 'bundled_clips.dart';
import 'check_in_choice.dart';
import 'clip_library.dart';
import 'crash_reporting.dart';
import 'duck_audio_context.dart';
import 'location_recovery.dart';
import 'player_completion.dart';
import 'pocket_pulse.dart';
import 'pulse_output.dart';
import 'ride_health.dart';
import 'ride_log_export.dart';
import 'ride_progress.dart';
import 'thermal_gateway.dart';
import 'ride_timeout.dart';
import 'self_audio_interruption.dart';
import 'route_legs.dart';
import 'spoken_copy.dart';
import 'wake_alert_output.dart';
import 'wake_escalation.dart';
import 'wake_suspension.dart';
import 'wind_down.dart';

/// Runs one ride, between any two stations on the network.
///
/// Given the rider's origin and destination, [JourneyPlanner] works out the
/// chain, the interchanges and the overshoot pin; this registers a geofence per
/// station on that chain (plus a second, larger outer approach fence for each
/// interchange and the destination), speaks an announcement as the ride passes
/// each one, and logs every event so accuracy can be judged from a real ride.
///
/// Registration is with geofence_service's DART engine: the plugin subscribes
/// to the fl_location stream and does per-fix distance math, it never creates
/// an OS-level region (verified in plugin source 6.0.0, 19 Jul 2026). Two
/// facts follow. There is no iOS 20-region cap, so long chains need no fence
/// windowing; and the "(native)" tag these logs put on ENTER events only
/// distinguishes the plugin's fence-crossing engine from the RideProgress
/// chain backstop, both of which starve together when the fix stream dies.
class GeofenceChainService {
  GeofenceChainService({
    required this.onLog,
    this.onDestinationReached,
    this.onRawFix,
    this.onProgress,
    this.onWakeLadderLive,
    this.onAlarmRang,
    this.onAlarmAnswered,
    this.onWindDownLive,
    this.onAlightingAt,
    this.onWrongWay,
    this.onAutoOff,
    this.onIosToneCommand,
    this.onIosVibrate,
    this.sarvamGreeting = false,
    this.sarvamClips = false,
    Analytics? analytics,
    ThermalGateway? thermal,
  }) : _analytics = analytics ?? Analytics(enabled: false),
       _thermal = thermal ?? const ThermalGateway();

  /// How hot the phone says it is. Injected like [_analytics], so a replay or a
  /// desk test can hand in a fake instead of a method channel that no test
  /// binding answers.
  final ThermalGateway _thermal;

  /// The last state written to the ride log, so only CHANGES are recorded. A
  /// line a minute saying "nominal" would bury the moment it stopped being
  /// nominal, which is the only moment anyone will ever look for.
  ThermalState? _lastThermal;

  /// When the phone was last asked. Every 60 s: thermal state moves over
  /// minutes of sustained load, not seconds, and this rides the same tick as
  /// the pulse and the wind-down.
  DateTime? _thermalAskedAt;
  static const _thermalInterval = Duration(seconds: 60);

  /// The two analytics events this app has, and the rider's opt-out.
  ///
  /// Injected rather than reached for, so a test can watch what a ride would
  /// have reported without a network, and so the DEFAULT is disabled: a
  /// GeofenceChainService built without being handed one sends nothing, which
  /// is the right way round for a switch about a rider's data.
  final Analytics _analytics;

  /// Debug-only flag (owner decision 17 Jul, slice 2 of the clip feature):
  /// station announcements play as full-phrase Sarvam clips when the pushed
  /// pack has the file, device TTS otherwise. Android only, like the
  /// greeting slice; see ClipLibrary for the delivery and matching rules.
  final bool sarvamClips;

  /// Debug-only bench flag (17 Jul 2026): play the bundled Sarvam greeting
  /// clip at Start instead of TTS speaking "Welcome to Commute Guardian",
  /// the first taste of the clip pack feature. Android only; iOS keeps the
  /// full TTS welcome untouched (its shared-session rules get their own
  /// slice). Off by default so the Start path stays byte-identical to the
  /// benched behavior unless the debug toggle turns it on.
  final bool sarvamGreeting;

  /// Marks the outer approach fence for a two-stage station, keeping its
  /// region id distinct from the inner station fence.
  static const _approachSuffix = '#approach';

  final void Function(String message) onLog;

  /// Fires once, when the ride announces arrival at its destination. The UI's
  /// turnaround default (next origin = this ride's destination) must not trust
  /// a ride that never got there: a bench Start/Stop at home planted Kalyan as
  /// the origin while the rider stood near Shahad (13 Jul).
  final void Function()? onDestinationReached;

  /// Every raw fix, as received. The UI keeps the latest one so that at ride
  /// end it can name the rider's position instantly instead of waking the GPS
  /// cold, which indoors can hang past any patience (13 Jul bench: blank
  /// origin under a stale chip).
  final void Function(fl.Location location)? onRawFix;

  /// Fires when the rider provably reaches a further station along the chain,
  /// carrying [RideProgress.reachedIndex].
  ///
  /// Screen 4 draws the whole ride from this. It is emitted from HERE rather
  /// than re-derived in the UI from the raw fix stream, so that the chain has
  /// exactly one projector. Fires only on CHANGE, so a 1 Hz fix stream does not
  /// become a 1 Hz stream of identical messages across the isolate boundary.
  final void Function(int reachedIndex, bool atStation)? onProgress;

  /// Fires when the wake ladder starts asking to be acknowledged, stands down,
  /// or CLIMBS A RUNG.
  ///
  /// The UI listens so it can show its manual "I'm awake" button and hold the
  /// native media session (the thing that routes an earphone tap to us) only
  /// while a ladder is actually asking to be acknowledged. The rung drives the
  /// alert screen's glow; liveness alone would hold the quietest glow through
  /// the loudest alarm.
  ///
  /// The station is the one the ladder rings FOR. On a ride with a change that
  /// is the interchange first, and a screen that assumed the destination named
  /// the wrong stop while the voice named the right one.
  final void Function(bool live, int rung, bool climbing, String? stationId)?
  onWakeLadderLive;

  /// The alarm for a station began asking, and the rider answered it. For the
  /// history row, so neither may ever decide anything about the ride.
  ///
  /// `passedStationId` is the last station the train had reached, null before
  /// the first one.
  final void Function(String stationId)? onAlarmRang;
  final void Function(String stationId, String? passedStationId)?
  onAlarmAnswered;

  /// Fires when the post-arrival auto-off countdown starts, stops, or has its
  /// deadline moved. The handler mirrors it into the notification's [End now]
  /// and [Extend 10 min] buttons, the debug screen's equivalents, and Screen 5.
  ///
  /// Carries the deadline because Screen 5 shows the rider how long they have.
  /// AN EXTEND MOVES THE DEADLINE WITHOUT CHANGING [live], so anything watching
  /// only liveness would show the old countdown for ten more minutes.
  final void Function(bool live, DateTime? endsAt, Duration window)?
  onWindDownLive;

  /// Fires when the station the rider will alight at changes, which happens
  /// exactly once per overshoot and never on a ride that goes to plan.
  ///
  /// SEPARATE FROM [onWindDownLive] because a re-arm at an overshoot pin does
  /// not change liveness or the deadline, so anything keyed to those would miss
  /// it entirely. That is the same trap the wind-down deadline and the wake
  /// rung both fell into: the flag is not the state.
  final void Function(String stationId)? onAlightingAt;

  /// The rider reached [stationId], one stop the wrong way, or null once they are
  /// back on the route. At most one of each per ride.
  final void Function(String? stationId)? onWrongWay;

  /// The auto-off countdown expired (or [End now] was pressed): the ride is
  /// over and the whole service should tear itself down. Owned by the
  /// handler because only it may stop the foreground service.
  final void Function()? onAutoOff;

  /// iOS only: carries a ladder tone command ('startTone'/'stopTone') toward
  /// the native AVAudioPlayer in AppDelegate, over the same
  /// service -> main -> media_ack hop the session seizure uses. See
  /// WakeAlertOutput.onIosToneCommand for why the tone left audioplayers.
  final void Function(String command, double volume)? onIosToneCommand;

  /// iOS Pocket Pulse vibration bench. See PulseOutput.buzz.
  final void Function()? onIosVibrate;

  Journey? _journey;

  final FlutterTts _tts = FlutterTts();
  RideProgress? _rideProgress;

  /// The chain and the voice this ride is running with, for a caller that has
  /// to render something about the ride and cannot reach inside it.
  ///
  /// READ ONLY, AND DELIBERATELY NARROW. The foreground handler owns the
  /// ongoing notification and needs station names to write its line; handing
  /// out the whole [Journey] would invite a second projector against the same
  /// chain, which is the shape that cost Churchgate its alarm.
  List<Station> get chain => _journey?.chain ?? const [];
  AppLanguage get language => _language;

  /// The alarm the rider asked for, which the lock screen states.
  bool get wakeEnabled => _wakeEnabled;

  /// Which line each part of this ride runs on, for the colours of the lock
  /// screen card.
  List<RouteLeg> get legs => _legs;
  List<RouteLeg> _legs = const [];

  /// The station to get off at, for a rider who was carried past their stop.
  Station? get carriedTo {
    for (final pin in _journey?.overshootStations ?? const <Station>[]) {
      if (pin.id == _alightStationId) return pin;
    }
    return null;
  }

  /// Where the rider changes trains. The arrival estimate stays silent until
  /// the last change is behind them: nobody knows how long the wait will be.
  Set<String> get changeStationIds => {
    for (final interchange in _journey?.interchanges ?? const <Interchange>[])
      interchange.stationId,
  };

  /// The last index handed to [onProgress]. Starts at -1, which is also
  /// RideProgress's "nothing confirmed yet", so a ride that has not reached a
  /// station never emits.
  int _lastPublishedIndex = -1;

  /// The at-station half of the last published position. See [onProgress].
  bool _lastPublishedAtStation = false;
  WakeEscalation? _wakeEscalation;
  WakeAlertOutput? _wakeOutput;
  WindDown? _windDown;

  /// The last rung published, so a climb is noticed as a change.
  int _wakeLadderRung = 0;

  bool _windDownLive = false;

  /// The last deadline published, so an Extend is noticed as a change.
  DateTime? _windDownEndsAt;

  /// The four-hour backstop for a ride nobody ended. Null between rides.
  RideTimeout? _rideTimeout;

  /// Two of the edge states, GPS_LOST and STALL. Notices only: it cannot move
  /// the chain or touch an alert.
  RideHealth? _rideHealth;

  /// The last alight station published, so a move to an overshoot pin is
  /// noticed as a change. Null until WindDown exists.
  String? _alightStationId;

  /// The volume of the last engine Tone action, while a ladder is live.
  /// The tick watchdog re-asserts the tone at this volume every 5 seconds,
  /// which caps the 15 Jul iOS tone gap (TTS killing the loop between
  /// rungs) at one tick instead of a whole rung interval.
  double? _wakeToneVolume;

  /// Bench safety for the debug wake test only: with no train, the ceiling
  /// station never arrives, so after this deadline the test synthesizes it
  /// through the REAL engine path. Real ladders have the real ceiling.
  DateTime? _wakeTestCeilingAt;
  Station? _wakeTestCeiling;
  static const _wakeTestTimeout = Duration(minutes: 2, seconds: 30);
  File? _logFile;
  StreamSubscription<fl.Location>? _rawLocationSub;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  AudioSession? _session;

  /// Keeps the wake engine from mistaking this app's own audio for the rider
  /// taking a call. See [SelfAudioInterruptionFilter] for the bench evidence.
  final _selfInterruption = SelfAudioInterruptionFilter();

  /// Pocket Pulse's hands. Built with the ride and nulled with it, which is
  /// what makes a pulse structurally unable to outlive the journey: there is
  /// nothing left for it to sound through. See docs/design/pocket-pulse.md.
  PulseOutput? _pulseOutput;

  /// Pocket Pulse's head: WHEN to chime. Rides the same [onTick] the other
  /// engines do, so the feature adds no timer and no wakeups.
  PocketPulse? _pocketPulse;

  /// Whether the rider asked for a buzz alongside the chime. Read from the
  /// store at start, like the interval.
  bool _pulseVibrate = true;

  /// Clips currently queued or playing. TTS has [_pendingSpeaks]; this is its
  /// counterpart, and together they are what "the app is talking right now"
  /// means to Pocket Pulse.
  int _pendingClips = 0;

  /// Pulse chimes currently sounding.
  ///
  /// NOT part of "the app is talking": the pulse is the least important sound
  /// this app makes and must never suppress anything. It exists only so the
  /// chime holds and releases the shared audio session like every other sound,
  /// which it did not do until the 14 Aug 2026 ride showed the rider's music
  /// staying ducked between announcements.
  int _pendingPulses = 0;

  /// How many announcements are queued or speaking. Drives the ducking window
  /// (the session is released only when the last one finishes) and Pocket
  /// Pulse's "the announcer is busy" suppression.
  ///
  /// The queue itself is [_audio] now, shared with clips. It used to be a
  /// separate `_speaking` future, which is exactly what let a clip start on top
  /// of a half-spoken welcome.
  int _pendingSpeaks = 0;

  /// Completed when the CURRENT utterance actually finishes speaking, on
  /// Android only.
  ///
  /// THIS EXISTS BECAUSE ANNOUNCEMENTS DID NOT DUCK THE RIDER'S MUSIC, on
  /// every Android ride, for the life of the project. `awaitSpeakCompletion`
  /// is honoured by the plugin ONLY in QUEUE_FLUSH mode, and the ride runs in
  /// QUEUE_ADD so a short approach ping cannot flush a long interchange
  /// script. Under QUEUE_ADD `speak()` returns AT ONCE, so [_speak]'s finally
  /// block ran while the words were still queued and deactivated the audio
  /// session 91 ms after activating it. Measured 30 Jul: requestAudioFocus at
  /// 22:41:06.465, abandonAudioFocus at 22:41:06.556, and `dumpsys audio`
  /// showed an empty ducked list for the whole announcement while the pulse
  /// chime (which holds its own focus for the sound's real duration) ducked
  /// correctly.
  ///
  /// The codebase already knew half of this: the farewell path works around
  /// the same fact by flipping to QUEUE_FLUSH for that one utterance. Nobody
  /// had connected it to ducking.
  Completer<void>? _utteranceDone;

  /// The pushed Sarvam clip pack, or null when clips are off or absent.
  ClipLibrary? _clips;

  /// What this ride speaks in, fixed at Start. Every engine was built with
  /// it, so nothing here may change it under a running ride.
  AppLanguage _language = AppLanguage.english;

  /// The ride's clipless sentences (welcome, farewell, the self test) in
  /// [_language]. The station and wake lines come from the clip-backed
  /// templates instead: see announcement_templates.dart.
  SpokenCopy _copy = const SpokenCopy();

  /// ONE QUEUE FOR EVERYTHING THE RIDE SAYS, clips and speech alike.
  ///
  /// This used to be a second, separate chain, and the comment on it accepted
  /// one race on purpose: "a clip starting while an earlier TTS line still
  /// speaks is accepted for this slice because Android TTS gives no completion
  /// to await mid-ride (QUEUE_ADD)".
  ///
  /// THAT PREMISE DIED ON 30 JUL 2026, when [_utteranceDone] was added to fix
  /// ducking. Android now waits for the ENGINE's completion, and iOS honours
  /// `awaitSpeakCompletion`, so on both platforms the speech future already
  /// resolves when the words actually stop. Nothing was left to accept, and
  /// the accepted race duly happened in the field.
  ///
  /// THE 13 AUG 2026 RIDE: the welcome began at 17:14:04.023 and the origin's
  /// clip began at 17:14:04.033, ten milliseconds later, two voices at once in
  /// the rider's earphones. Both rides that day opened that way, because the
  /// origin is announced on the ride's very first fix, which lands while the
  /// welcome is still talking.
  ///
  /// Merging the chains costs one ordering guarantee and buys the obvious one:
  /// nothing the app says can start until the last thing it said has finished.
  /// THE QUEUE ITSELF, and the one place a line may overtake another.
  ///
  /// Everything that makes a voice goes through it: clips, announcements, the
  /// pre-warm, the farewell. The wake ladder's lines go through it URGENT.
  /// [AudioQueue] carries the evidence for both rules, and it lives in its own
  /// file with no plugins in it so that those rules have real tests.
  late final AudioQueue _audio = AudioQueue(onLog: _log);

  /// Mirrors the spike's live state so [_speak] knows not to release the
  /// shared audio session while the alarm tone is looping.
  bool _wakeLadderLive = false;

  /// What this ride will report to analytics when it ends, and nothing more
  /// than this. Four booleans, no station, no line, no duration.
  ///
  /// They are HISTORICAL, unlike [_wakeLadderLive] and the rest of the live
  /// state, because the question they answer is asked at teardown when every
  /// live flag has already been cleared. "Did the alarm ever have to work on
  /// this ride, and did it" cannot be reconstructed from a flag that is false
  /// by the time anyone looks.
  bool _destinationAnnounced = false;
  bool _overshot = false;
  bool _timedOut = false;
  bool _wakeArmedThisRide = false;
  bool _wakeAnsweredThisRide = false;

  Future<void> start({
    required String originId,
    required String destinationId,
    // Pocket Pulse's settings arrive as VALUES, not as store keys, for the same
    // reason origin and destination do: the handler owns the store and this
    // owns the ride. Importing the handler's key constants here would make the
    // dependency circular.
    int pulseIntervalS = 0,
    bool pulseVibrate = true,
    // Also a VALUE from the store, for the same reason. It is read once, at
    // Start: a rider who changes language mid-ride keeps the voice the ride
    // began in, because every engine renders its sentences from the language
    // it was built with and the clip pack is opened from one directory.
    AppLanguage language = AppLanguage.english,
    // From the store, read once at Start like the language. See
    // [_mustAlwaysSpeak] for what "only your stop" is allowed to mean.
    bool announceEveryStation = true,
    // FROM THE STORE, never DateTime.now() here. A service the OS recreated
    // mid-ride calls start() again, and a fresh clock would hand a forgotten
    // ride another four hours, every time it was recreated.
    DateTime? rideStartedAt,
    // Measured by the UI at Start and carried through the store. A LOG LINE,
    // never a decision: nothing in the ride reads it.
    double? alarmVolume,
    double? mediaVolume,
    bool? earphonesAtStart,
    // Whether Screen 3's commit window already said the two station names out
    // loud. Shortens the welcome so a rider is not told their route twice in
    // five seconds. False on every path without a window.
    bool routeAlreadySpoken = false,
    // The chain the rider CHOSE, from the store like the ids beside it. Null
    // is the ordinary route, and is what every ride before C7c has.
    List<String>? routeChainIds,
  }) async {
    // A FULL PHONE STILL GETS ITS ALARM. This is the first line of a ride, and
    // a storage error here used to end the start before any station was watched.
    _logFile = null;
    await _step('ride log', () async => _logFile = await _createLogFile());

    await _step('permission state', _logPermissionState);
    // THE INSTRUMENT THE 11 AUG SILENT ALARM DID NOT HAVE. That ride log showed
    // the ladder go live, seize the session exclusively, and climb all three
    // rungs, while the owner heard nothing. Every layer reported success and
    // nothing recorded the one number that decides whether success is audible.
    //
    // Handed in rather than read here, because the channel that answers is
    // registered on the main engine and this isolate has its own. Negative or
    // absent means the platform would not say. Android reads STREAM_ALARM and
    // iOS reads outputVolume: see RideServiceClient.alarmVolume for why those
    // are different questions.
    _log(
      'Alarm volume at start: '
      '${alarmVolume == null || alarmVolume < 0 ? 'unavailable' : '${(alarmVolume * 100).round()}%'}',
    );
    // THE OTHER HALF OF "I HEARD NOTHING". The line above covers the tone; this
    // one covers everything the app SAYS, which rides the media stream, and
    // where the sound was going to come out. Both are diagnostics: they are
    // read off a log after a ride nobody heard, and neither changes the ride.
    _log(
      'Audio at start: media volume '
      '${mediaVolume == null || mediaVolume < 0 ? 'unavailable' : '${(mediaVolume * 100).round()}%'}'
      ', output '
      '${earphonesAtStart == null
          ? 'unknown'
          : earphonesAtStart
          ? 'earphones'
          : 'phone speaker'}',
    );

    final repo = await StationRepository.load();
    final Journey journey;
    try {
      // ALONG THE CHOSEN CORRIDOR, not just between the two ids. Two ids do
      // not name a route: Ghansoli to CSMT runs via Vashi or via Thane, and
      // the planner picks one on a two-station tiebreak. This is the ride
      // itself, so getting it wrong here means every announcement, the wake
      // ladder and the corridor test all watch a chain the rider is not on.
      // A chain that no longer plans falls back to the ordinary route rather
      // than ending the ride: see [JourneyPlanner.planAlong].
      journey = repo.planner.planAlong(
        originId: originId,
        destinationId: destinationId,
        routeChainIds: routeChainIds,
      );
    } catch (error) {
      // The picker plans the same route before enabling Start, so this should be
      // unreachable. Log rather than throw: a crash inside the foreground-service
      // isolate takes the whole ride down silently.
      _log('Cannot plan $originId -> $destinationId: $error');
      // AND END IT. Returning alone left Travel Mode on the rider's screen with
      // no chain and no alarm behind it, which is the one state that must not
      // exist. The ordinary ending says out loud that Travel Mode is over.
      onAutoOff?.call();
      return;
    }
    // AND IT SAYS SO WHEN IT COULD NOT. planAlong falls back silently, on
    // purpose: a resume must never lose a ride over a stale chain. But silent
    // in the CODE is not the same as silent in the LOG, and the one failure
    // this whole feature exists to prevent (the ride running down a corridor
    // the rider did not choose) would otherwise be invisible on a real ride.
    final riding = journey.chain.map((s) => s.id).toList();
    if (routeChainIds != null &&
        !repo.planner.sameChain(riding, routeChainIds)) {
      // NAMED, NOT COUNTED. A first draft of this line printed the two chain
      // LENGTHS, which is the same weakness the test for this feature had:
      // two corridors of equal length are exactly the dangerous case, and
      // "stored 20 stations, riding 20" says nothing about the ride that
      // matters most. The first station they disagree at is where the ride
      // left her route.
      var at = 'the end of the chain';
      for (var i = 0; i < riding.length || i < routeChainIds.length; i++) {
        final a = i < riding.length ? riding[i] : null;
        final b = i < routeChainIds.length ? routeChainIds[i] : null;
        if (a != b) {
          at = 'station $i, chose ${b ?? 'nothing'}, riding ${a ?? 'nothing'}';
          break;
        }
      }
      _log(
        'CHOSEN ROUTE NOT HONOURED: diverges at $at. '
        'Falling back to the ordinary route.',
      );
    }
    _journey = journey;
    _legs = routeLegs([for (final s in journey.chain) s.id], repo.linesById);
    _language = language;
    _copy = SpokenCopy(language);
    if (language != AppLanguage.english) {
      _log('LANGUAGE ${language.tag}, announcements and clips both.');
    }
    // Every journey-shaped engine is built from the journey and nothing else,
    // through the factories, so the replay tool cannot drift from the service
    // the way it did when it silently stopped passing the overshoot pins.
    // RideHealth joined them when WRONG_DIRECTION gave it pins of its own.
    _rideProgress = RideProgress.forJourney(journey, language: language);
    _windDown = WindDown.forJourney(journey, language: language);
    _wakeEscalation = WakeEscalation.forJourney(journey, language: language);
    // A ride starting on a service that already ran one must not inherit a
    // raised sustained flag: it would spend the whole new ride treating real
    // calls as our own alarm. stop() clears it, but a restart that never went
    // through stop() would not.
    _selfInterruption.noteSustainedOwnAudioEnded();
    // THE WAKE TOGGLE RESETS EVERY RIDE, and this is where "per journey, never
    // sticky" is actually enforced. A service that already ran one ride must
    // not inherit an alarm the rider switched off in August, and neither must
    // a restarted one: this runs on every start(), not only on construction.
    _wakeEnabled = true;
    _inRealCall = false;
    _wakeSuspension = WakeSuspension();
    _callWatch = AndroidCallWatch();
    _callModeUnreadable = false;
    _locationRecovery = LocationRecovery();
    _announceEveryStation = announceEveryStation;
    _wakeOutput = WakeAlertOutput(
      log: _log,
      onIosToneCommand: onIosToneCommand,
      onIosVibrate: onIosVibrate,
    );
    _pulseOutput = PulseOutput(
      log: _log,
      interruptionFilter: _selfInterruption,
      onIosVibrate: onIosVibrate,
    );

    // The interval crosses the isolate boundary through the STORE, the same
    // way the Sarvam flags do, because settings live in drift and the service
    // isolate never opens that database. The store is also what a RESTARTED
    // service reads, which is what keeps the pulse alive across the restart
    // the 30 Jul swipe bench showed is possible.
    // ANDed WITH THE PLATFORM, not just honoured. iOS forbids background
    // haptics, which is a founding premise of this project, so PulseOutput.buzz
    // returns at its first line there. Storing the rider's raw preference made
    // an iPhone ride log claim "PULSE every 45s, with vibration" (10 Aug 2026,
    // 21:28, Shahad to Dombivli) for a buzz that could not physically happen.
    // A log that claims an output it cannot produce sends the next diagnosis
    // looking for a broken vibrator instead of a dead control, which is the same
    // lesson as the 22 Jul farewell that read as an auto-off.
    // STILL PLATFORM-GATED, and the 10 Aug rule is unchanged: this flag is what
    // the ride log CLAIMS, so it may never be true where no vibration is even
    // attempted. What changed on 11 Aug is that iOS now has a path to attempt
    // one (the kSystemSoundID_Vibrate bench), so the condition is "Android, or
    // iOS with the native hook wired" rather than "Android".
    //
    // It is still a claim about a REQUEST, never about a felt buzz. Whether iOS
    // honours the request from the background is the entire question the bench
    // exists to answer, and PulseOutput.buzz logs each attempt separately so
    // the log can be read either way.
    _pulseVibrate =
        pulseVibrate && (Platform.isAndroid || onIosVibrate != null);
    _pocketPulse = PocketPulse(
      intervalS: pulseIntervalS,
      startedAt: DateTime.now(),
    );
    _rideTimeout = RideTimeout(
      startedAt: rideStartedAt ?? DateTime.now(),
      language: language,
    );
    _rideHealth = RideHealth.forJourney(journey, language: language);
    // The count IS the measurement: weekly active riders means three or more
    // rides in a week, so this event carries no properties at all. Not
    // awaited, because nothing about starting a ride may wait on a network.
    unawaited(_analytics.trackRideStarted());
    // QUEUED, not sent, and the log says the difference. `trackEvent` writes to
    // disk and the SDK's own timer transmits, so this line means the event
    // exists, never that it arrived. The matching TELEMETRY line at the bottom
    // of `stop()` is the one that reports a send.
    // AND WHEN IT IS OFF, WHICH OF THE TWO REASONS. See
    // [Analytics.inactiveReason]: a rider's opt-out and a build with no key in
    // it are not the same problem, and this line used to name both at once.
    _log(
      _analytics.isActive
          ? 'TELEMETRY ride_started queued.'
          : 'TELEMETRY off: ${_analytics.inactiveReason}.',
    );
    if (pulseIntervalS > 0) {
      _log(
        'PULSE every ${pulseIntervalS}s'
        '${_pulseVibrate ? ", with vibration" : ""}.',
      );
    }

    if (sarvamClips) await _step('clips', () => _openClips(language));

    // EVERYTHING FROM HERE TO THE LOCATION STREAM IS ABOUT SOUND, and none of
    // it may stop the ride from watching the line. A voice engine that throws
    // or hangs costs the rider a voice; the alarm tone and the vibration need
    // no voice engine at all.
    await _step('audio session', _configureAudio);

    // The Settings picker only offers languages TtsLanguageGateway found on
    // this device, so this tag is one the engine answered to. If it somehow
    // is not, flutter_tts keeps its default voice and the words still come
    // out: wrong accent, never silence.
    await _step('voice', () async {
      await _tts.setLanguage(language.tag);
      await _tts.setSpeechRate(0.45);
      await _tts.awaitSpeakCompletion(true);
    });
    // The single source of truth for "the words have stopped". Registered on
    // both platforms because it costs nothing, but only AWAITED on Android
    // (see _speak): iOS honours awaitSpeakCompletion and its shared-session
    // behaviour is device-proven, so it is left exactly as it was.
    // THE INSTRUMENT THE PRE-WARM QUESTION NEEDED, and never had. Section 4.2
    // asks for geofence-to-voice latency under one second, and the ride logs
    // could not answer it: every SPEAK line records when an announcement was
    // DECIDED, and the gap between that and the first sound was invisible. So
    // the six replays could not show a problem, which is not the same as
    // showing there is none.
    _tts.setStartHandler(_noteSpeechStarted);
    // Completion gets its own wrapper because it is the only one of the three
    // that means the engine reached the end of the sentence. A cancel and an
    // error also release the waiter, and logging a duration for either would
    // report speech that did not happen.
    _tts.setCompletionHandler(_noteSpeechFinished);
    // LOGGED, added 21 Aug 2026, and it is an instrument rather than a fix.
    // The whole Kalyan silence rests on iOS firing NEITHER didFinish nor
    // didCancel when the session moves under a live utterance, and nothing in
    // the log could tell "no callback came" from "a cancel came and we ignored
    // it". The stand-down now calls _tts.stop() first, and this line is how the
    // next bench says whether that produced a real cancel or whether the
    // identical() guard in _releaseLadderAudio did the releasing. One line, on
    // a path that fires at most once per ladder.
    _tts.setCancelHandler(() {
      _log('VOICE cancelled by us.');
      _finishUtterance();
    });
    _tts.setErrorHandler((dynamic message) {
      _log('Announcement error: $message');
      _finishUtterance();
    });
    if (Platform.isAndroid) {
      // flutter_tts defaults to QUEUE_FLUSH on Android: a second speak()
      // cuts off whatever is still playing. If a GPS gap drops the first
      // fix inside both of a two-stage station's fences, both ENTERs speak
      // back-to-back and the long interchange script could be flushed
      // mid-sentence by the short approach ping. QUEUE_ADD (1) plays each
      // announcement in full, in order. iOS queues natively and does not
      // implement setQueueMode, hence the platform guard.
      await _step('voice queue', () => _tts.setQueueMode(1));
    }

    // PRE-WARM (section 4.2). Fired here rather than just before the welcome,
    // because firing it next to the thing it is meant to speed up would buy
    // nothing: what it actually buys is the engine loading WHILE the geofence
    // regions below are registered.
    //
    // Not awaited, and it cannot delay the ride: it is queued on the same
    // chain every announcement uses, so the welcome simply follows it.
    unawaited(_preWarmTts());

    Geofencing.instance.setup(printsDebugLog: true);
    Geofencing.instance.addGeofenceStatusChangedListener(_onStatusChanged);
    Geofencing.instance.addGeofenceErrorCallbackListener(_onGeofenceError);

    final approachRadiusM = journey.approachRadiusM;
    final regions = <GeofenceRegion>{};
    // The overshoot pins need fences too. They are not chain members (they can
    // fork past a terminus), but the net is worthless without a trigger: on
    // 13 Jul the overshoot warning fired off the pin's native fence.
    for (final station in [...journey.chain, ...journey.overshootStations]) {
      regions.add(
        GeofenceRegion.circular(
          id: station.id,
          data: station.name,
          center: LatLng(station.lat, station.lng),
          radius: station.radiusM.toDouble(),
        ),
      );
      final approachRadius = approachRadiusM[station.id];
      if (approachRadius != null) {
        regions.add(
          GeofenceRegion.circular(
            id: '${station.id}$_approachSuffix',
            data: station.name,
            center: LatLng(station.lat, station.lng),
            radius: approachRadius.toDouble(),
          ),
        );
      }
    }

    _log('Planned journey: ${journey.chain.map((s) => s.name).join(' -> ')}');
    // THE RIDER'S OWN PICK, when the planner chose a different platform for
    // them across a foot overbridge.
    //
    // Added 27 Aug 2026 off the back of a desk bench that could not be read.
    // The chain line above ends at "Parel" whether the rider asked for Parel
    // or for Prabhadevi, so the one artifact a tester can actually send back
    // could not tell the two apart, and the walk this build exists to
    // announce was invisible in it. The History row had the answer and the
    // log did not.
    final walkOn = journey.walkOnStationName;
    if (walkOn != null) {
      _log(
        'Asked for ${walkOn.en}, which is across the foot overbridge from '
        '${journey.chain.last.name}. The ride ends at '
        '${journey.chain.last.name} and the arrival says so.',
      );
    }
    for (final interchange in journey.interchanges) {
      _log(
        'Change trains at ${interchange.stationId} onto '
        '${interchange.toLineShortName} towards '
        // The ride log stays English whatever the ride speaks: it is read at
        // a desk, beside English code, by one person.
        '${interchange.towardsStationName.en}'
        '${interchange.platform == null ? '' : ' (platform ${interchange.platform})'}',
      );
    }

    _regions = regions;
    await _openLocation();

    // Spoken the moment the ride is live: confirms through the earphones
    // that Travel Mode (and the audio path every announcement depends on)
    // actually started, and teaches the one gesture that ends it.
    final destinationName = journey.chain
        .firstWhere((s) => s.id == journey.destinationStationId)
        .nameIn(language);
    final originName = journey.chain.first.nameIn(language);
    final welcomeBody = _copy.welcomeBody(
      routeAlreadySpoken: routeAlreadySpoken,
      origin: originName,
      destination: destinationName,
    );
    // A ride that comes back is not a new one. On 31 Dec 2026 a resume spoke
    // the whole 14 s welcome as the train left Ghansoli. The clock tells the
    // two apart, because a resume keeps the start time of the first ride, and
    // so does a service the OS recreated.
    if (rideStartedAt != null &&
        DateTime.now().difference(rideStartedAt) > _resumedAfter) {
      final line = _copy.rideContinues(
        origin: originName,
        destination: destinationName,
      );
      _log('SPEAK resumed: $line');
      unawaited(_speak(line));
      return;
    }
    // THE GREETING CLIP IS ENGLISH AUDIO, bundled in the APK (it is not part
    // of the pushed pack), so it may only greet an English ride. The other
    // two languages take the TTS path, which speaks the same sentence in the
    // right voice.
    if (sarvamGreeting &&
        Platform.isAndroid &&
        language == AppLanguage.english) {
      // Clip greets, TTS still speaks the dynamic route line: the route
      // confirmation and the TTS-path self-test both survive the clip.
      _greetThenSpeak(welcomeBody);
    } else {
      final welcome = _fullWelcome(welcomeBody);
      _log('SPEAK welcome: $welcome');
      unawaited(_speak(welcome));
    }
  }

  /// One preparation or clean-up step that the ride must survive.
  ///
  /// BOUNDED AS WELL AS CAUGHT. A call into the phone that never answers stops
  /// a ride exactly as dead as one that throws, and leaves less in the log.
  Future<void> _step(
    String what,
    Future<void> Function() run, {
    Duration limit = const Duration(seconds: 10),
  }) async {
    try {
      await run().timeout(limit);
    } catch (error, stackTrace) {
      _log('FAULT $what: $error');
      CrashReporting.report(error, stackTrace);
    }
  }

  /// Runs one engine so that its failure cannot take the next one down.
  ///
  /// THE WAKE ALARM IS THE LAST ENGINE ON BOTH PATHS, the fix and the tick, so
  /// until 29 Dec 2026 anything that threw ahead of it (a health notice, a
  /// history count, a log line on a full phone) silenced it, on every fix, for
  /// the rest of the ride. Each engine now fails alone. Reported once per
  /// engine: the same fault comes back every second.
  void _guard(String what, void Function() run) {
    try {
      run();
    } catch (error, stackTrace) {
      if (!_faultsSeen.add(what)) return;
      _log('FAULT $what: $error');
      CrashReporting.report(error, stackTrace);
    }
  }

  final Set<String> _faultsSeen = {};

  Future<void> _logPermissionState() async {
    final locationAlways = await Permission.locationAlways.status;
    final ignoringBatteryOpt =
        await FlutterForegroundTask.isIgnoringBatteryOptimizations;
    // Notifications carry the ride's only UI-independent controls, and on iOS
    // they are the only acknowledgement route that survives the app being
    // swiped away or the earphone tap going to the music app. A rider who
    // answered "Not now" in onboarding therefore rides without an ack the
    // moment their screen is off, and nothing anywhere recorded that until
    // now. Recorded rather than acted on: a ride is the wrong moment to argue
    // with someone about a permission, and a log line is what tells us how
    // often it actually happens across the beta.
    final notifications = await Permission.notification.status;
    _log(
      'Permission state at start: locationAlways=$locationAlways, '
      'notifications=$notifications, '
      'ignoringBatteryOptimizations=$ignoringBatteryOpt',
    );
  }

  Future<void> _openClips(AppLanguage language) async {
    // ONE RESOLUTION, SHARED WITH THE WRITER. BundledClips unpacks the
    // in-app pack into this exact directory at launch, so the reader and
    // the writer must agree on where it is; two copies of a path expression
    // is a silence waiting to happen. See bundled_clips.dart for why the
    // two platforms differ (they expose different reachable directories)
    // and for the per-language subdirectory rule.
    final dir = await BundledClips.clipsRoot();
    final root = dir == null ? null : Directory('${dir.path}/${language.tag}');
    final clips = root != null && await root.exists()
        ? ClipLibrary.open(root)
        : null;
    if (clips != null) {
      _clips = clips;
      _log('CLIPS enabled from ${root!.path}, ${clips.length} in manifest');
    } else if (root != null && await root.exists()) {
      _log(
        'CLIPS pack has no readable manifest.json, using device TTS. '
        'Rebuild it with tool/build_clip_assets.py.',
      );
    } else {
      _log('CLIPS requested but no pack found, using device TTS.');
    }
  }

  LocationRecovery _locationRecovery = LocationRecovery();
  Set<GeofenceRegion> _regions = const {};
  bool _reopeningLocation = false;
  bool _saidLocationOff = false;

  /// Whether this ride is listening for the train at all.
  bool get isWatching => _rawLocationSub != null;

  /// Opens the location stream, at Start and again from [_reopenLocation].
  ///
  /// THE TWO HALVES FAIL APART. The raw stream is what the ride runs on, and
  /// the geofences are log lines, so their failure must not cost the stream.
  Future<void> _openLocation() async {
    try {
      // Independent of geofencing_api's own internal fl_location stream:
      // logs every raw fix (including ones geofencing_api would silently
      // drop for low accuracy) so a real ride's log proves whether GPS
      // fixes are arriving at all, and at what accuracy.
      _rawLocationSub =
          fl.FlLocation.getLocationStream(
            accuracy: fl.LocationAccuracy.navigation,
            // Ask for ~1 Hz (fl_location default is 5000ms). iOS already delivers
            // ~1s; on Android this tightens cadence WHEN GPS is flowing, giving the
            // RideProgress backstop more fixes and better lead time. It does NOT
            // beat OEM Doze gaps (a phone that suppresses location for minutes
            // ignores this) - that is the separate background-survival fix.
            interval: 1000,
          ).listen(
            _onRawLocation,
            onError: _onRawLocationError,
            onDone: () {
              _log('Raw location stream ended.');
              _locationRecovery.onTrouble(DateTime.now());
            },
          );
    } catch (error) {
      _log('Raw location stream failed to start: $error');
      _locationRecovery.onTrouble(DateTime.now());
    }
    try {
      await Geofencing.instance.start(regions: _regions);
    } catch (error) {
      _log('Geofencing chain failed to start: $error');
    }
  }

  /// Closes the location stream and opens it again. See [LocationRecovery].
  ///
  /// BOTH LISTENERS GO FIRST, ours and the geofences', because the plugin
  /// shares one stream between them and asks the phone again only when nobody
  /// is left on the old one.
  Future<void> _reopenLocation() async {
    if (_reopeningLocation) return;
    _reopeningLocation = true;
    try {
      if (!await fl.FlLocation.isLocationServicesEnabled) {
        if (!_saidLocationOff) _log('GPS location is switched off.');
        _saidLocationOff = true;
        _locationRecovery.onSwitchedOff();
        return;
      }
      _saidLocationOff = false;
      _log('GPS no fixes, opening the location stream again.');
      final old = _rawLocationSub;
      _rawLocationSub = null;
      await _step('old location stream', () async => old?.cancel());
      await _step('old geofences', Geofencing.instance.stop);
      // The ride may have ended while the phone was answering.
      if (_journey == null) return;
      await _openLocation();
      if (_journey == null) {
        await _rawLocationSub?.cancel();
        _rawLocationSub = null;
        await Geofencing.instance.stop();
      }
    } catch (error, stackTrace) {
      _log('FAULT reopening location: $error');
      CrashReporting.report(error, stackTrace);
    } finally {
      _reopeningLocation = false;
    }
  }

  /// A start time older than this is a ride that was already under way.
  static const _resumedAfter = Duration(minutes: 1);

  /// The one place the spoken greeting sentence joins the route line, so the
  /// clipless path and the clip-failure path cannot drift apart.
  String _fullWelcome(String welcomeBody) => '${_copy.welcome()} $welcomeBody';

  /// The Sarvam clip that can replace this announcement, or null for TTS.
  /// Null whenever clips are off, the pack lacks the file, or the sentence
  /// is not byte-identical to the clip's template (interchange scripts and
  /// other dynamic lines always miss on purpose; see clip_library.dart).
  File? _clipForAnnouncement(Announcement announcement) {
    final clips = _clips;
    final chain = _journey?.chain;
    if (clips == null || chain == null) return null;
    final index = chain.indexWhere((s) => s.id == announcement.stationId);
    if (index == -1) return null;
    final kind = announcementClipKind(
      announcement: announcement,
      stationName: chain[index].nameIn(_language),
      language: _language,
    );
    if (kind == null) return null;
    return clips.clipFor(
      announcement.stationId,
      kind,
      expectedSentence: announcement.text,
    );
  }

  /// Queues a clip behind any clips already playing. A failed clip drops to
  /// the device TTS floor with the exact same sentence, so the rider loses
  /// the nicer voice, never the information.
  ///
  /// [wake] is a line of the alarm: it goes ahead of what is waiting, and the
  /// rider's answer cuts it off.
  void _enqueueClip(File clip, {required String floorText, bool wake = false}) {
    _pendingClips++;
    unawaited(
      _audio.add(() async {
        try {
          // THE SESSION, exactly as _speakNow takes it. Clips used to duck
          // only through the audioplayers AudioContext and never touched
          // _session at all, so nothing ever handed the ducking back: on the
          // 13 Aug 2026 ride the owner's music dipped for a clip and stayed
          // quiet for the rest of the journey, unducking once at Kalyan,
          // which is the one clip on that ride whose player failed. Speech
          // was always paired; clips never were.
          //
          // STAMPED FIRST, added 14 Aug 2026. befaca4 took the session here
          // but left the stamp inside _playClipFile, after activation, so an
          // interruption raised by this very line reached the wake engine as
          // a real call. _speakNow has always opened the window before
          // setActive and its comment says why. The stamp inside
          // _playClipFile stays: the two calls cover the two separate
          // moments our own audio can disturb the session.
          _selfInterruption.noteOwnAudioStarted(DateTime.now());
          await _session?.setActive(true);
          _log('CLIP ${clip.uri.pathSegments.last}');
          await _playClipFile(clip, wake: wake);
        } catch (error) {
          _log('CLIP failed, using device TTS: $error');
          // _speakNow, NOT _speak. This code is already running INSIDE a queue
          // job, and _speak enqueues a NEW one, whose future cannot complete
          // until this job returns. Awaiting it here deadlocks the ride's
          // announcer on its first failed clip, and a failed clip is not rare
          // (4 of 14 on the 13 Aug 2026 ride).
          _pendingSpeaks++;
          await _speakNow(floorText);
        } finally {
          _pendingClips--;
          await _releaseAudioSessionIfIdle();
        }
        // The pump catches what escapes, so one bad clip drops to the floor
        // instead of silencing every clip queued behind it for the rest of
        // the ride.
      }, urgent: wake),
    );
  }

  /// Plays one clip file through the announcement duck: music dips while
  /// the clip speaks, comes back after, same shape as the greeting slice.
  ///
  /// Throws only when the clip NEVER BECAME SOUND, which is the only case the
  /// caller may answer by speaking the sentence again.
  ///
  /// THE 13 AUG 2026 RIDE MADE THAT DISTINCTION MATTER. Four clips of fourteen
  /// finished playing and then had the identical sentence spoken over the top
  /// of them twelve seconds later, because `onPlayerComplete` never arrived and
  /// the old code read a missing COMPLETION EVENT as a failed CLIP. The rider
  /// heard every one of those announcements twice. A missing event is not a
  /// missing announcement, so the wait now ends quietly and the queue moves on.
  Future<void> _playClipFile(File clip, {bool wake = false}) async {
    final player = ap.AudioPlayer();
    var started = false;
    final cut = wake ? _wakeClipCut = Completer<void>() : null;
    try {
      await player.setAudioContext(_clipDuckContext);
      // completionOf, NEVER onPlayerComplete raw. See player_completion.dart
      // for the audioplayers type lie this exists to disarm, and for what it
      // cost on the 14 Aug 2026 ride.
      final completed = completionOf(player);
      _selfInterruption.noteOwnAudioStarted(DateTime.now());
      await player.play(ap.DeviceFileSource(clip.path));
      // Past this line the file is playing. Anything that goes wrong now is a
      // bookkeeping problem, never a silent rider.
      started = true;

      // Wait for the clip's OWN length where the platform will report it,
      // rather than a flat twelve seconds for a two second station name. The
      // margin covers the gap between the last sample and the event.
      final duration = await player.getDuration();
      final budget = duration == null
          ? _clipCompletionCap
          : duration + const Duration(seconds: 2);
      await Future.any([completed, ?cut?.future]).timeout(
        budget < _clipCompletionCap ? budget : _clipCompletionCap,
        onTimeout: () {
          // Quietly. See the note above: the words were heard.
          _log(
            'CLIP completion never arrived after '
            '${budget.inMilliseconds}ms, continuing.',
          );
          return null;
        },
      );
    } catch (error) {
      if (started) {
        // Played, then something failed on the way out. Not worth repeating
        // the sentence over the rider.
        _log('CLIP played but did not close cleanly: $error');
        return;
      }
      rethrow;
    } finally {
      if (cut != null && identical(_wakeClipCut, cut)) _wakeClipCut = null;
      unawaited(player.release());
    }
  }

  /// Completed when the rider answers, which stops the wake recording that is
  /// playing. Null when none is.
  Completer<void>? _wakeClipCut;

  /// Ceiling on waiting for a clip to report that it finished. The longest
  /// template runs about 8 s, so this only ever bites when the platform has
  /// stopped answering.
  static const _clipCompletionCap = Duration(seconds: 12);

  /// Android transient duck, the same shape [_speak]'s session takes: the
  /// clip is a navigation prompt, not a media track.
  static final ap.AudioContext _clipDuckContext = ap.AudioContext(
    android: const ap.AudioContextAndroid(
      isSpeakerphoneOn: false,
      audioMode: ap.AndroidAudioMode.normal,
      stayAwake: false,
      contentType: ap.AndroidContentType.speech,
      usageType: ap.AndroidUsageType.assistanceNavigationGuidance,
      audioFocus: ap.AndroidAudioFocus.gainTransientMayDuck,
    ),
    // THE iOS BLOCK WAS MISSING ENTIRELY UNTIL 14 Aug 2026, and an omitted one
    // is not "leave the session alone": audioplayers substitutes
    // AudioContextIOS(), which is `playback` with NO options, and that is
    // EXCLUSIVE. So every clip interrupted the rider's music and let it resume
    // afterwards, instead of ducking under it, for as long as clips have
    // existed. See duck_audio_context.dart.
    iOS: duckingIosContext,
  );

  /// Queues the bundled greeting clip and, right behind it, the spoken
  /// welcome. Every failure path falls through to TTS: the clip is an
  /// enhancement and must never cost the rider the route confirmation.
  ///
  /// THE GREETING WAITS ITS TURN LIKE EVERY OTHER SOUND, since 30 Dec 2026. It
  /// used to play outside the queue, so a ride started inside its origin's own
  /// fence said "Now approaching Thane" over the greeting, 84 ms into it. The
  /// owner heard it, and both desk rides that day logged it.
  ///
  /// TWO JOBS, NOT ONE, so an urgent wake line can still go between them, and
  /// both queued in the same breath so no station can.
  void _greetThenSpeak(String welcomeBody) {
    var greeted = false;
    _pendingClips++;
    unawaited(
      _audio.add(() async {
        try {
          // The same session, in the same order, as [_enqueueClip].
          _selfInterruption.noteOwnAudioStarted(DateTime.now());
          await _session?.setActive(true);
          _log('GREETING clip: welcome_greeting.wav');
          greeted = await _playGreeting();
        } catch (error) {
          _log('GREETING clip failed, using device TTS: $error');
        } finally {
          _pendingClips--;
          await _releaseAudioSessionIfIdle();
        }
      }),
    );
    _pendingSpeaks++;
    unawaited(
      _audio.add(() {
        // Decided HERE, when the clip has had its turn, not when it was queued.
        final line = greeted ? welcomeBody : _fullWelcome(welcomeBody);
        _log('SPEAK welcome: $line');
        return _speakNow(line);
      }),
    );
  }

  /// Plays the greeting to its end. True once it became sound, whatever went
  /// wrong afterwards.
  ///
  /// A MISSING COMPLETION EVENT IS NOT A MISSING GREETING, the same distinction
  /// _playClipFile had to learn on 13 Aug 2026. Speaking [_fullWelcome] then
  /// would greet a rider who has just been greeted, and onPlayerComplete failed
  /// to arrive for 4 clips of 14 on that ride, so this is not a rare path.
  Future<bool> _playGreeting() async {
    final player = ap.AudioPlayer();
    var started = false;
    try {
      await player.setAudioContext(_clipDuckContext);
      final completed = completionOf(player);
      _selfInterruption.noteOwnAudioStarted(DateTime.now());
      await player.play(ap.AssetSource('audio/welcome_greeting.wav'));
      // Past this line the greeting is sounding.
      started = true;
      // The clip is 1.7 s; a wedged player must not hold the welcome hostage.
      await completed.timeout(const Duration(seconds: 6));
      return true;
    } catch (error) {
      if (!started) rethrow;
      _log('GREETING clip played but did not close cleanly: $error');
      return true;
    } finally {
      unawaited(player.release());
    }
  }

  /// The announcement session: duck the rider's music while speaking, get out
  /// of the way after.
  ///
  /// `speech()` on its own is EXCLUSIVE on iOS (category playback, no
  /// options): activating it over a podcast interrupts the podcast rather
  /// than ducking it, and its spokenAudio mode means "PAUSE other audio on
  /// activation" (it exists for podcast apps); that is what STOPPED the
  /// rider's music outright in the 13 Jul bench test. Duck + mix under the
  /// voicePrompt (navigation prompt) mode is the wanted shape: duck, talk,
  /// get out of the way. notifyOthersOnDeactivation is what actually tells
  /// the other app to come back to full volume when we deactivate. On
  /// Android, `speech()` asks for AUDIOFOCUS_GAIN (permanent), which tells a
  /// music app to stop and never hands focus back; transient may-duck is what
  /// a navigation prompt takes, and we must not duck ourselves.
  static final AudioSessionConfiguration _duckProfile =
      const AudioSessionConfiguration.speech().copyWith(
        avAudioSessionCategoryOptions:
            AVAudioSessionCategoryOptions.duckOthers |
            AVAudioSessionCategoryOptions.mixWithOthers,
        avAudioSessionMode: AVAudioSessionMode.voicePrompt,
        avAudioSessionSetActiveOptions:
            AVAudioSessionSetActiveOptions.notifyOthersOnDeactivation,
        androidAudioFocusGainType:
            AndroidAudioFocusGainType.gainTransientMayDuck,
        androidAudioAttributes: const AndroidAudioAttributes(
          contentType: AndroidAudioContentType.speech,
          usage: AndroidAudioUsage.assistanceNavigationGuidance,
        ),
        androidWillPauseWhenDucked: false,
      );

  /// The ladder seized the session exclusively (tone context has no
  /// mixWithOthers on iOS, and the UI-side native seizure owns Now Playing).
  /// On stand-down, put the duck profile back so the next ordinary
  /// announcement ducks the rider's music instead of interrupting it, then
  /// release the session so the music comes back at all.
  Future<void> _releaseLadderAudio() async {
    // THE ORDER OF THESE FOUR STEPS IS THE WHOLE FIX, 21 Aug 2026 (evening).
    //
    // Reconfiguring the session UNDER A LIVE UTTERANCE is what kills the iOS
    // synthesizer. The 21 Aug morning ride showed the symptom (an ack
    // mid-sentence silenced the rest of the journey) and the bounded wait
    // added that afternoon rescued the QUEUE but not the SOUND: the bench that
    // evening acked 3.9 s into the check-in, the wait gave up on schedule at
    // 20.0 s, and the very next line, "Good, you are awake", produced no
    // `VOICE started` either. A queue that advances every 20 s in silence is
    // not a working announcer.
    //
    // So: stop the words, THEN move the session, THEN release the waiter.
    // The waiter goes last on purpose. Completing it lets the queue advance,
    // and the next line must not start speaking until the duck profile is back
    // in place, or it walks straight into the reconfigure that just killed
    // this one.
    final waiter = _utteranceDone;
    final recording = _wakeClipCut;
    if (recording != null && !recording.isCompleted) {
      _log('WAKE audio: ladder recording cut short.');
      recording.complete();
    }
    try {
      if (waiter != null) {
        // Stopping is also the right PRODUCT behaviour, not only the fix. The
        // rider pressed the button. Finishing the sentence that asks them to
        // press the button is nagging someone who already answered.
        try {
          await _tts.stop();
        } catch (error) {
          _log('Could not stop the ladder line: $error');
        }
      }
      await _session?.configure(_duckProfile);
      // Through the shared idle test, which also counts clips. This used to
      // check _pendingSpeaks alone, so a clip playing as the ladder stood down
      // could have the session pulled from under it, or leave it held.
      await _releaseAudioSessionIfIdle();
      _log('WAKE audio: session handed back.');
    } catch (error) {
      _log('Could not restore the announcement audio profile: $error');
    } finally {
      // `identical`, NOT a null check. `_tts.stop()` fires the cancel handler
      // on some platforms, which already released this waiter and let the
      // queue move on to a NEW utterance. Completing blindly here would then
      // cut that innocent next line off before it had spoken a word.
      if (waiter != null && identical(_utteranceDone, waiter)) {
        _log('WAKE audio: ladder line cut short by the ack.');
        _finishUtterance();
      }
    }
  }

  /// Configures a ducking spoken-audio session, but deliberately does NOT
  /// activate it: [_speak] activates only for as long as it is actually
  /// speaking. Holding the session active for the whole ride is what caused the
  /// 12 Jul field bug, where a podcast already playing when Travel Mode started
  /// was ducked and then stayed quiet for the rest of the journey.
  Future<void> _configureAudio() async {
    final session = await AudioSession.instance;
    _session = session;
    await session.configure(_duckProfile);

    // Audio-session interruptions, which mean DIFFERENT THINGS per platform
    // and are handled apart because of it.
    //
    // Android: still the call signal (locked decision 8, on a call means
    // awake), because there is no CallKit and the ringtone genuinely
    // interrupts us.
    // iOS: means we lost audio, nothing more. Calls arrive through CallKit
    // instead. See [_onIosAudioInterruption] for why the proxy was retired.
    //
    // The log lines are load-bearing: replay_ride.dart parses them to
    // reproduce call handling from a real ride's log.
    _interruptionSub = session.interruptionEventStream.listen((event) {
      if (Platform.isIOS) {
        _onIosAudioInterruption(begin: event.begin);
      } else {
        _onAndroidAudioInterruption(begin: event.begin, now: DateTime.now());
      }
    });

    if (Platform.isIOS) {
      // Makes flutter_tts speak through the shared session configured above
      // instead of standing up a second one of its own. CAUTION: inside the
      // plugin this call also runs AVAudioSession.setActive(true), which is
      // what grabbed audio focus the moment Travel Mode started in the 13 Jul
      // bench test. It is undone right below.
      await _tts.setSharedInstance(true);
      // flutter_tts deactivates the session after EVERY utterance, which would
      // bob the music's volume between the two back-to-back announcements of a
      // two-stage station. _speak owns the deactivation instead, releasing once
      // per RUN of announcements.
      await _tts.autoStopSharedSession(false);
      await _tts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playback,
        [
          IosTextToSpeechAudioCategoryOptions.duckOthers,
          IosTextToSpeechAudioCategoryOptions.mixWithOthers,
        ],
        IosTextToSpeechAudioMode.voicePrompt,
      );
      // Release the focus setSharedInstance grabbed. Travel Mode idling between
      // stations must not hold the duck; _speak activates per announcement and
      // the configured notifyOthersOnDeactivation tells other apps to come back
      // to full volume.
      try {
        await session.setActive(false);
      } catch (error) {
        _log('Could not release audio session at start: $error');
      }
    }
  }

  /// An audio-session interruption on iOS, where it means WE LOST AUDIO and
  /// nothing else.
  ///
  /// It used to mean "the rider is on a call" (locked decision 8), because the
  /// session was the only call signal we had. It was always a proxy, and a bad
  /// one: an AVAudioSession interruption is raised by a real call, by another
  /// app taking audio, by Siri or a timer, and by our own sounds colliding,
  /// and the session cannot say which. Guessing is what SelfAudioInterruption
  /// Filter existed to do, and on 23 Jul it guessed wrong: the rider started
  /// Music mid-ladder, we recorded it as our own audio, and the ladder went on
  /// logging rungs into silence.
  ///
  /// CallKit reports calls directly now (see [onNativeCallState]), so the
  /// proxy has no job left here and the two facts are separated: calls come
  /// from CallKit, lost audio comes from the session.
  ///
  /// THE POINT OF THE SPLIT is that it makes the classification harmless. The
  /// old response, standing a ladder down, was destructive, so a wrong guess
  /// cost a sleeping rider their alarm. Re-seizing is idempotent: if the sound
  /// was ours we already hold the session and nothing happens, and if another
  /// app took it we take it back. We no longer have to know which it was.
  /// An audio-session interruption on Android, where it IS the call signal
  /// (locked decision 8, on a call means awake). There is no CallKit here and
  /// the ringtone genuinely interrupts us, so this path is unchanged.
  ///
  /// SelfAudioInterruptionFilter stays load-bearing on this platform only: our
  /// own clip colliding with our own speech raises the same event, and feeding
  /// that to the engine stood a live ladder DOWN (21 Jul bench, reproduced
  /// 2 for 2; the 20 Jul Vasind case in the field). Withheld events are still
  /// logged, distinctly, because replay_ride.dart parses these lines and a
  /// silently dropped one would change how old rides replay.
  void _onAndroidAudioInterruption({
    required bool begin,
    required DateTime now,
  }) {
    if (_selfInterruption.shouldIgnore(begin: begin, now: now)) {
      _log(
        begin
            // Says what we KNOW (our own audio was playing, so we withheld
            // it) rather than what we were guessing (that the interruption
            // was ours). On 23 Jul the rider started Music mid-ladder and
            // this line claimed his music was our own audio.
            ? 'Audio session interrupted while our own audio played, withheld.'
            : 'Audio session interruption ended (withheld).',
      );
      // Withheld from the ENGINE, but still a question worth asking: a real
      // call that arrives while the alarm sounds looks exactly like our own
      // audio here, and only the phone can tell the two apart.
      _callWatch.onInterruption(begin: begin, now: now);
      unawaited(_readCallMode());
      return;
    }
    _log(
      begin
          ? 'Audio session interrupted, asking the phone whether it is a call.'
          : 'Audio session came back.',
    );
    _callWatch.onInterruption(begin: begin, now: now);
    unawaited(_readCallMode());
  }

  AndroidCallWatch _callWatch = AndroidCallWatch();
  bool _callModeUnreadable = false;

  /// Asks Android whether it is ringing or in a call, and tells the wake
  /// engine when the answer changes. See [AndroidCallWatch].
  ///
  /// THE TWO LINES BELOW ARE LOAD-BEARING: replay_ride.dart parses exactly
  /// these to reproduce a call, and they are now only ever written for one.
  Future<void> _readCallMode() async {
    bool? calling;
    try {
      final mode = await AndroidAudioManager().getMode().timeout(
        const Duration(seconds: 2),
      );
      calling =
          mode == AndroidAudioHardwareMode.ringtone ||
          mode == AndroidAudioHardwareMode.inCall ||
          mode == AndroidAudioHardwareMode.inCommunication;
    } catch (error) {
      // Once a ride: this is asked every five seconds.
      if (!_callModeUnreadable) {
        _log('Could not read the phone audio mode: $error');
      }
      _callModeUnreadable = true;
    }
    final now = DateTime.now();
    // An unreadable mode is no call, for the reason [AndroidCallWatch] gives.
    _handleWakeActions(
      _wakeEscalation?.onPhoneMode(inCall: calling ?? false, now: now) ??
          const [],
    );
    final changed = _callWatch.onReading(calling, now);
    if (changed == null) return;
    _log(
      changed
          ? 'Audio session interrupted (call or other audio).'
          : 'Audio session interruption ended.',
    );
    _inRealCall = changed;
    _syncWakeSuspension(now);
  }

  /// WORDING IS LOAD-BEARING. These lines must not read like the Android call
  /// lines, because replay_ride.dart parses those and would otherwise replay a
  /// lost-audio recovery as a call, inventing a hang-up catch-up that never
  /// happened. In particular this must never emit the bare
  /// "Audio session interruption ended." that the Android branch uses.
  ///
  /// RECOVERY IS DELIBERATELY LEFT TO THE ~5 s TICK, not done here. The tick
  /// already re-asserts the tone while a ladder is live, and startTone now
  /// re-seizes the session, so audio comes back within one tick either way.
  /// Doing it here as well would be worse than redundant: a REAL call raises
  /// this interruption too, and CallKit's stand-down arrives a moment later,
  /// so an immediate re-seize would restart the alarm into a ringing call and
  /// only then be told to stop. Waiting a tick lets CallKit win that race, and
  /// once a ladder has stood down there is no tone volume left to re-assert.
  void _onIosAudioInterruption({required bool begin}) {
    if (!begin) {
      _log('Audio regained (iOS interruption ended).');
      return;
    }
    _log(
      _wakeToneVolume == null
          // Nothing of ours is sounding, so there is nothing to rescue.
          // Announcements are one-shot and the next one activates the session
          // for itself.
          ? 'Audio lost (iOS interruption), nothing sounding.'
          : 'Audio lost (iOS interruption) with a ladder live, '
                'the tone watchdog will re-seize.',
    );
  }

  /// iOS CallKit call state, arriving from the main isolate. On iOS this is
  /// now the ONLY thing that tells the wake engine about a call.
  ///
  /// The audio session used to do it, and could not: it sees a call only while
  /// it is active, which on iOS means only while we happen to be making noise.
  /// The 23 Jul bench answered a real call in silence and the app logged
  /// nothing at all. CallKit reports calls whoever owns audio.
  ///
  /// It also cannot be fooled the way the session could. A session
  /// interruption is raised by calls, by other apps, by Siri and by our own
  /// sounds alike; CallKit reports calls and only calls, so the rider starting
  /// Music can never again read as "the rider is on a call".
  void onNativeCallState(bool inCall) {
    // Load-bearing, like the interruption lines: a ride log has to show which
    // signal moved the ladder, or a later session cannot tell a CallKit
    // suspension from a session one.
    _log(inCall ? 'Call started (CallKit).' : 'Call ended (CallKit).');
    _handlePulseActions(
      _pocketPulse?.onCallState(inCall, DateTime.now()) ?? const [],
    );
    // Through the one authority, never straight at the engine: see
    // [_syncWakeSuspension] for the alarm this stops re-arming.
    _inRealCall = inCall;
    _syncWakeSuspension(DateTime.now());
  }

  /// What the iOS audio session did when the alarm asked for it, arriving from
  /// the main isolate the same way the CallKit state does.
  ///
  /// Records whether the alarm is actually SOUNDING, which no line in this log
  /// could say before 24 Jul. A refused seizure went to NSLog, which a
  /// sideloaded build never shows, so a ladder climbing in silence wrote
  /// exactly the same lines as one the rider could hear: on 24 Jul seven rungs
  /// at full volume were logged into nothing. "exclusive" also means the
  /// earphone tap can reach us; "ducked" means the rider's music kept the
  /// buttons and only the on-screen button will ack.
  ///
  /// Mostly iOS. Android's tone runs through audioplayers, which reports its
  /// own failures on the Dart side; since 13 Oct 2026 Android sends only the
  /// alarm-volume raise and restore notes here.
  ///
  /// THE FULL STOP IS ADDED ONLY WHEN MISSING. Native notes that already end
  /// in one were logged with two ("restored to 65%..") until 13 Oct 2026.
  ///
  /// AND IT ANSWERS A HELD CHECK-IN. The ladder-start note is the one moment
  /// the service learns whether the earphone tap can reach us at all, so the
  /// iPhone check-in waits for it. See [_holdCheckIn].
  void onNativeAudioNote(String note) {
    _log(note.endsWith('.') ? 'WAKE audio: $note' : 'WAKE audio: $note.');
    final earphoneAck = earphoneAckFromSessionNote(note);
    if (earphoneAck == null) return;
    final held = _takeHeldCheckIn();
    if (held == null) return;
    if (earphoneAck) {
      _speakWakeLine(held.text);
    } else {
      _log(
        'WAKE check-in: the earphone tap cannot reach us, asking for the '
        'screen button instead.',
      );
      _speakWakeLine(held.screen);
    }
  }

  /// How long an iPhone check-in waits for the session answer.
  ///
  /// The slowest answer on record is 1.38 s (23 Sep 2026 evening, a NONE).
  /// The check-in leads rung 1 by 25 s, so waiting costs the rider nothing,
  /// and past this limit the earphone version is spoken anyway: a check-in
  /// that waits forever is a silent alarm.
  static const checkInHoldLimit = Duration(milliseconds: 2500);

  ({String text, String screen})? _heldCheckIn;
  Timer? _checkInHoldTimer;

  /// Holds the check-in until the ladder's session answer says which version
  /// is true. iOS only: Android acks earphone taps through its own media
  /// session whatever else is playing, so its check-in never waits.
  void _holdCheckIn(String text, String screen) {
    _checkInHoldTimer?.cancel();
    _heldCheckIn = (text: text, screen: screen);
    _checkInHoldTimer = Timer(checkInHoldLimit, () {
      final held = _takeHeldCheckIn();
      if (held == null) return;
      _log(
        'WAKE check-in: no session answer in '
        '${checkInHoldLimit.inMilliseconds} ms, speaking the earphone version.',
      );
      _speakWakeLine(held.text);
    });
  }

  ({String text, String screen})? _takeHeldCheckIn() {
    _checkInHoldTimer?.cancel();
    _checkInHoldTimer = null;
    final held = _heldCheckIn;
    _heldCheckIn = null;
    return held;
  }

  void _speakWakeLine(String text) {
    _log('WAKE speak: $text');
    // URGENT, the only caller that is. The check-in and the ladder's spoken
    // rungs are the lines the whole product exists to deliver, and on 14 Sep
    // 2026 the check-in queued behind six catch-up clips for the stations a
    // GPS blackout had hidden. It still cannot cut into a line already
    // speaking: two voices at once is the 13 Aug 2026 bug and costs more than
    // 10 s of lateness.
    //
    // THE RECORDING FIRST, since 30 Dec 2026. A phone whose voice engine is
    // missing or broken played every station and stayed silent for "Wake up!".
    //
    // ANDROID ONLY. On an iPhone the live ladder holds the audio session
    // exclusively, and that is what lets the earphone tap reach us. Playing a
    // file sets the ducking session over it (see [duckingIosContext]).
    final clip = Platform.isAndroid ? _clips?.clipForSentence(text) : null;
    if (clip != null) {
      _enqueueClip(clip, floorText: text, wake: true);
      return;
    }
    unawaited(_speak(text, urgent: true));
  }

  /// Speaks [text], ducking other audio only for the duration of the speech.
  ///
  /// Calls are serialized on one chain, so a fix arriving mid-announcement
  /// queues behind it rather than cutting it off. The session is deactivated
  /// only once the last queued announcement has finished, so a run of them (the
  /// Thane approach ping followed by the interchange script) ducks the music
  /// once rather than bobbing its volume between sentences.
  /// Releases whatever utterance is waiting. Idempotent and safe to call when
  /// nothing is speaking: a cancel and a completion can both arrive for the
  /// same utterance, and a double completion would throw.
  void _finishUtterance() {
    final done = _utteranceDone;
    _utteranceDone = null;
    if (done != null && !done.isCompleted) done.complete();
  }

  /// When the pending utterance was handed to the engine, so [_noteSpeechStarted]
  /// can say how long it took to become sound.
  DateTime? _spokenAt;

  /// When the engine actually started making noise, so [_noteSpeechFinished]
  /// can say how long the sentence took to speak.
  DateTime? _voiceStartedAt;

  /// Whether the current utterance's 20 s wait already gave up.
  ///
  /// THE BENCH THIS EXISTS FOR, 16 Aug 2026: the welcome timed out at exactly
  /// 20.0 s on the 3T with clips off, and the log could not say whether the
  /// engine was still speaking or the completion event was lost. Those need
  /// opposite fixes (a longer wait, or not waiting on that event at all), and
  /// the difference was invisible because a late completion is dropped in
  /// silence. Now it is not.
  bool _utteranceTimedOut = false;

  /// The engine has started making noise. Logs decision-to-voice latency,
  /// which is the number section 4.2 sets a one second budget for and the one
  /// no ride has ever reported.
  void _noteSpeechStarted() {
    final at = _spokenAt;
    if (at == null) return;
    _spokenAt = null;
    final now = DateTime.now();
    _voiceStartedAt = now;
    _log('VOICE started ${now.difference(at).inMilliseconds}ms after the call');
  }

  /// The engine reached the end of the sentence. Logs how long it spoke, and
  /// says so explicitly when the 20 s wait had already given up on it.
  void _noteSpeechFinished() {
    final at = _voiceStartedAt;
    _voiceStartedAt = null;
    final lateBy = _utteranceTimedOut ? ', after the wait gave up' : '';
    _utteranceTimedOut = false;
    if (at != null) {
      _log(
        'VOICE finished after '
        '${DateTime.now().difference(at).inMilliseconds}ms of speech$lateBy',
      );
    }
    _finishUtterance();
  }

  /// How long the voice engine may take to accept a line. On Android it answers
  /// at once and speaks later, so only a dead engine is this slow.
  static const _voiceAnswers = Duration(seconds: 8);

  /// Queues one line and returns when THAT line has been spoken, not when the
  /// queue has emptied.
  ///
  /// `urgent` is the wake ladder's, and only the wake ladder's. See
  /// [AudioQueue.add] for what it may and may not overtake.
  Future<void> _speak(String text, {bool urgent = false}) {
    _pendingSpeaks++;
    return _audio.add(() => _speakNow(text), urgent: urgent);
  }

  /// Speaks one line WITHOUT queueing it. Callers already inside a queue job
  /// use this; everyone else uses [_speak]. The caller owns the matching
  /// `_pendingSpeaks++`.
  ///
  /// THE CALL ITSELF IS BOUNDED, not only the wait for the words to end. When
  /// a phone's voice engine is missing or broken, flutter_tts parks the call
  /// and never answers it. The pre-warm is the first job of every ride, so on
  /// such a phone that one silent space held the queue and no clip behind it
  /// was ever heard, while the tracking went on (reported 30 Dec 2026).
  Future<void> _speakNow(String text) async {
    {
      try {
        // Activating the session is itself one half of the collision, so the
        // window opens here rather than after the utterance starts.
        _selfInterruption.noteOwnAudioStarted(DateTime.now());
        await _session?.setActive(true);
        // Wait for the ENGINE to say it has finished, not for speak() to
        // return, because under QUEUE_ADD those are not the same moment and
        // the difference is the whole ducking bug. Bounded: the longest
        // interchange script runs about 8 s at rate 0.45 and the welcome about
        // 14 s, and a TTS engine that never reports completion must not wedge
        // every later announcement of the ride behind it.
        //
        // BOTH PLATFORMS SINCE 21 AUG 2026, and iOS is the one that needed it.
        // The wait used to be Android-only, on the reasoning that iOS honours
        // awaitSpeakCompletion and could simply be awaited. It does, until the
        // utterance is killed rather than finished: on the 21 Aug ride the
        // rider acked the Kalyan ladder MID-SENTENCE, standing it down
        // reconfigured the audio session under a live AVSpeechSynthesizer, and
        // iOS fired neither didFinish nor didCancel. The speak() future never
        // completed, so the announcer queue wedged and `_pendingSpeaks`
        // stuck at 1.
        // Every announcement for the remaining nine minutes of the ride was
        // queued and never spoken: the arrival at the destination, the
        // wind-down, and the farewell. The log's only trace was one line,
        // `PULSE slot abandoned: announcer busy 60s`.
        final done = Completer<void>();
        _utteranceDone = done;
        _spokenAt = DateTime.now();
        _utteranceTimedOut = false;
        if (Platform.isAndroid) {
          await _tts.speak(text).timeout(_voiceAnswers);
        } else {
          // NOT AWAITED ON iOS, and that is the fix rather than an oversight.
          // With awaitSpeakCompletion(true) this future resolves from the same
          // didFinish/didCancel that feed `done`, so awaiting it adds nothing
          // the completer does not already give us, and it is precisely what
          // hangs when neither callback fires. The timeout below can only
          // rescue the chain if nothing upstream of it can block forever.
          unawaited(
            _tts.speak(text).catchError((Object error) {
              _log('Announcement failed: $error');
              _finishUtterance();
              return 0;
            }),
          );
        }
        await done.future.timeout(
          // 30, NOT 20, RAISED 21 Aug 2026 BY A FALSE POSITIVE ON THE 3T.
          // The Titwala welcome spoke for 19186 ms and the 20 s bound fired
          // 400 ms before the engine's own completion arrived. Nothing was
          // wrong: the sentence is simply that long at rate 0.45. A wait that
          // gives up on a HEALTHY utterance releases the audio session while
          // the words are still coming out, which is the 30 Jul 2026 duck bug
          // wearing a new hat. The bound exists for an engine that has died,
          // and 30 s clears the longest real line by a comfortable margin.
          const Duration(seconds: 30),
          onTimeout: () {
            _log('Announcement completion never arrived, continuing.');
            _utteranceTimedOut = true;
            if (identical(_utteranceDone, done)) _utteranceDone = null;
          },
        );
      } catch (error) {
        // Swallowed so one failed announcement cannot poison the chain and
        // silence every announcement after it for the rest of the ride.
        _log('Announcement failed: $error');
        // Release the waiter too. Swallowing the error kept the CHAIN alive
        // but left a completer that no callback will ever complete, which is
        // the same wedge by a slower route.
        _finishUtterance();
      } finally {
        _pendingSpeaks--;
        await _releaseAudioSessionIfIdle();
      }
    }
  }

  /// Hands the audio session back once NOTHING of ours is making noise.
  ///
  /// The rule itself lives in [audioSessionIsIdle], with the evidence for each
  /// of its four terms: two rides (clips, 13 Aug 2026; the pulse chime,
  /// 14 Aug) and one bench (the ladder, 15 Jul). Speech cost nothing, because
  /// speech has always released what it activated.
  ///
  /// It is a free function so that it can have real tests: this service cannot
  /// be built under the test binding, so anything decided in here can only
  /// ever be guarded from source.
  Future<void> _releaseAudioSessionIfIdle() async {
    if (!audioSessionIsIdle(
      pendingSpeaks: _pendingSpeaks,
      pendingClips: _pendingClips,
      pendingPulses: _pendingPulses,
      wakeLadderLive: _wakeLadderLive,
    )) {
      return;
    }
    await _session?.setActive(false);
  }

  /// Loads the TTS engine before the ride needs it, by speaking one silent
  /// space (handover section 4.2).
  ///
  /// WHAT THIS IS AND IS NOT WORTH. The engine's cold start is a real cost,
  /// but the app already pays it during the WELCOME line, which speaks seconds
  /// into every ride. So no station announcement was ever the cold one, which
  /// is the likeliest reason no ride log has shown a latency problem. What
  /// this buys is the welcome itself, and the [_noteSpeechStarted] instrument
  /// added beside it is what will say on the next ride whether that was worth
  /// having. If it was not, this method is a two line deletion.
  ///
  /// IT GOES THROUGH [_speak], deliberately. Calling `_tts.speak` directly
  /// would skip the audio-session discipline every other utterance obeys, and
  /// inside the plugin that call activates the session: doing it raw at ride
  /// start is exactly the shape of the 13 Jul bench bug, where Travel Mode
  /// grabbed audio focus the moment it began.
  ///
  /// The volume is dropped and restored ON THE SAME CHAIN, so the restore
  /// cannot land after the welcome has been queued. Getting that ordering
  /// wrong would speak the welcome at volume zero, which is a silent first
  /// impression on the one line that proves the audio path works at all.
  Future<void> _preWarmTts() {
    final startedAt = DateTime.now();
    // ONE JOB, NOT THREE, and that is the whole reason this was rewritten when
    // the queue learned to be jumped. Three jobs left two gaps where an urgent
    // wake line could be inserted, and either gap sits between the mute and
    // the restore: the line would be spoken at volume zero, which is the
    // silent-welcome failure this method's own guard test exists to stop,
    // pointed at the one sentence that must never be missed.
    return _audio.add(() async {
      try {
        await _tts.setVolume(0).timeout(_voiceAnswers);
        // _speakNow, not _speak: this is already inside a job, so enqueueing a
        // second one and awaiting it here would deadlock the queue.
        _pendingSpeaks++;
        await _speakNow(' ');
      } finally {
        // Whatever happened. A voice left at zero is a silent ride.
        await _tts.setVolume(1).timeout(_voiceAnswers);
      }
      _log(
        'TTS pre-warm done in '
        '${DateTime.now().difference(startedAt).inMilliseconds}ms',
      );
    });
  }

  /// Debug-only: speaks a test line through the same [FlutterTts] instance
  /// and isolate real station announcements use, without needing a real or
  /// mocked GPS fix to trigger a geofence ENTER.
  Future<void> testAnnounce() async {
    _log('Test announcement requested.');
    // With clips on, the test exercises the REAL clip path end to end
    // (selection, queue, duck, file playback) with the origin's approach
    // clip; a bench in a living room never enters a fence, so this is the
    // only way to hear the path before a ride does. Clips off, or the file
    // missing, keeps the stock TTS self-test.
    final chain = _journey?.chain;
    if (_clips != null && chain != null && chain.isNotEmpty) {
      final origin = chain.first;
      final text = ClipKind.approach.render(
        origin.nameIn(_language),
        language: _language,
      );
      final clip = _clipForAnnouncement(
        Announcement(
          stationId: origin.id,
          kind: AnnouncementKind.approach,
          text: text,
        ),
      );
      if (clip != null) {
        _enqueueClip(clip, floorText: text);
        return;
      }
    }
    await _speak(_copy.testAnnouncement());
  }

  /// The rider changed the pulse interval MID-RIDE, from Settings.
  ///
  /// Re-anchors from now, so a rider switching crowd mode on hears the tighter
  /// cadence start immediately rather than after the old interval drains. The
  /// UI rewrites the store key in the same breath, so a service restarted after
  /// this reads the new value rather than the one the ride started with.
  void setPulseInterval(int? seconds) {
    _handlePulseActions(
      _pocketPulse?.setInterval(seconds, DateTime.now()) ?? const [],
    );
  }

  /// Debug-only, and it is THE BENCH INSTRUMENT for Pocket Pulse.
  ///
  /// Section 7 of docs/design/pocket-pulse.md asks for the audio risk to be
  /// spiked at the desk BEFORE the engine is built, a carve-out made 29 Jul
  /// that had slipped twice. This is what makes that possible: no engine, no
  /// timer, no settings, just the real chime through the real duck.
  ///
  /// [collideAfterMs] is bench item 2, and it is the one that matters. Firing
  /// a chime a few hundred milliseconds into a spoken line reproduces the
  /// 21 Jul collision, where our own audio raised an interruption that the
  /// service reads as "the rider took a call" and the wake ladder STOOD DOWN
  /// on a sleeping rider. With the stamp in PulseOutput the ride log should
  /// show the interruption attributed to our own audio and the ladder
  /// untouched. Without it, this is how we would find out on a train.
  Future<void> testPulse({int? collideAfterMs}) async {
    final output = _pulseOutput;
    if (output == null) {
      _log('PULSE test ignored: no ride is running.');
      return;
    }
    if (collideAfterMs == null) {
      _log('PULSE test chime.');
      await _chimeThroughSession(output);
      await output.buzz();
      return;
    }
    // A SWEEP, not a single offset, and the first run of this bench is why.
    // Firing one chime 150 ms after _speak() returns proved nothing: TTS takes
    // longer than that to produce sound, so the chime had come and gone before
    // any speech began and the "no interruption" result was untestable. The
    // sweep walks the chime across the whole utterance, so at least one lands
    // during session activation, one mid-sentence, and one at the tail.
    const offsets = [150, 700, 1500, 2500, 3500];
    _log('PULSE collision sweep: chimes at ${offsets.join(", ")} ms.');
    unawaited(
      _speak(
        'This is a long test announcement for the pocket pulse collision '
        'bench, and it needs to keep speaking for several seconds so that a '
        'chime can land in the middle of it more than once.',
      ),
    );
    var elapsed = 0;
    for (final at in offsets) {
      await Future<void>.delayed(Duration(milliseconds: at - elapsed));
      elapsed = at;
      _log('PULSE collision chime at ${at}ms.');
      await _chimeThroughSession(output);
    }
  }

  /// One chime, through the same audio-session discipline speech and clips
  /// obey. THE ONLY WAY THE SERVICE MAY SOUND A CHIME.
  ///
  /// Calling [PulseOutput.chime] directly is the 14 Aug 2026 bug: the chime
  /// ducks the rider's music through its own AudioContext, and on iOS that
  /// context is the app-wide shared AVAudioSession, so without a matching
  /// release the music stays down until something else happens to speak. The
  /// rider heard exactly that, every 45 s, for a whole leg.
  ///
  /// The counter is what makes the release safe rather than merely present: a
  /// chime that finishes while an announcement is still speaking must not pull
  /// the session out from under it, which is the same trap
  /// [_releaseAudioSessionIfIdle] was widened for on 13 Aug.
  Future<void> _chimeThroughSession(PulseOutput output) async {
    _pendingPulses++;
    try {
      // STAMPED BEFORE setActive, NOT AFTER, and this order is the whole
      // reason the 21 Jul 2026 bug is not back. Activating the session is
      // itself one half of the collision: it can raise an audio interruption,
      // the service feeds interruptions to the wake engine as "the rider took
      // a call", and SelfAudioInterruptionFilter's window only ever measures
      // FORWARD from the stamp. So an interruption raised by this line with
      // the stamp still to come is attributed to the rider, not to us.
      //
      // PulseOutput.chime stamps again just before play(), which is correct
      // and not redundant: the two calls open the window at the two separate
      // moments our own audio can disturb the session.
      //
      // _speakNow has always done it in this order and says so in its own
      // comment. The chime did not, because until today it never took the
      // session at all.
      _selfInterruption.noteOwnAudioStarted(DateTime.now());
      await _session?.setActive(true);
      await output.chime();
    } catch (error) {
      // NOT DEAD CODE, though it looks it: PulseOutput.chime is written to
      // swallow its own failures, so setActive(true) is the only thing that
      // SHOULD throw here. "Should" rather than "can": the output is
      // injected, and nothing enforces that contract on a double or on a
      // future rewrite.
      //
      // The setActive failure is real and observed, not theoretical. The
      // 14 Aug 2026 bench logged "Could not restore the announcement audio
      // profile: PlatformException(560557684)" when iOS refused the session
      // while another app held it, which is the same refusal (CannotInterrupt
      // Others) the wake ladder meets. A pulse must lose that argument
      // quietly.
      _log('PULSE chime failed: $error');
    } finally {
      // THE finally IS WHAT CARRIES THE FIX. A chime that threw on the way in
      // must still give the music back, or one refused session leaves the
      // rider's music ducked for the rest of the ride.
      _pendingPulses--;
      await _releaseAudioSessionIfIdle();
    }
  }

  /// Debug-only: benches the REAL wake engine with no train, by feeding it
  /// the arrival at the first critical station's trigger (one stop before
  /// it), exactly what RideProgress would emit there. Everything downstream
  /// is live: check-in, rungs, tone, vibration, media-session ack. Because
  /// no ceiling station will ever arrive at the bench, a synthesized
  /// ceiling arrival ends an unacknowledged test through the same real
  /// path after [_wakeTestTimeout].
  Future<void> testWakeAlert() async {
    final engine = _wakeEscalation;
    final journey = _journey;
    if (engine == null || journey == null) {
      _log('WAKE test ignored: no ride is running.');
      return;
    }
    if (engine.isLadderLive) {
      _log('WAKE test ignored: a ladder is already live.');
      return;
    }
    final chain = journey.chain;
    final firstTargetId = journey.interchanges.isNotEmpty
        ? journey.interchanges.first.stationId
        : journey.destinationStationId;
    final targetIndex = chain.indexWhere((s) => s.id == firstTargetId);
    if (targetIndex <= 0) {
      _log('WAKE test ignored: no trigger station before $firstTargetId.');
      return;
    }
    final trigger = chain[targetIndex - 1];
    _wakeTestCeiling = targetIndex + 1 < chain.length
        ? chain[targetIndex + 1]
        : null;
    _wakeTestCeilingAt = DateTime.now().add(_wakeTestTimeout);
    _log('WAKE test: synthesizing arrival at ${trigger.name}.');
    _handleWakeActions(
      engine.onStationEvent(
        Announcement(
          stationId: trigger.id,
          kind: AnnouncementKind.arrival,
          text: 'Wake test arrival.',
        ),
        DateTime.now(),
      ),
    );
  }

  /// Whether every station is spoken, or only the ones the rider must act on.
  ///
  /// Read once at Start from the store, like the language, because a ride
  /// should not change its voice halfway through.
  bool _announceEveryStation = true;

  /// What "only your stop" is still allowed to say, and every one of these is
  /// a station the rider has to DO something at.
  ///
  /// The row's own copy is the specification: "Off announces only your stop,
  /// and still wakes you." So:
  ///
  ///   - THE DESTINATION, which is the stop.
  ///   - AN INTERCHANGE, because a rider who misses one is as stranded as a
  ///     rider who misses their stop, and this switch is about commentary
  ///     rather than about instructions.
  ///   - AN OVERSHOOT, which is the safety net for the failure this whole
  ///     product exists to prevent. It is never optional.
  ///
  /// What goes quiet is the running commentary on stations the rider passes
  /// through, which is the only thing the switch was ever meant to turn off.
  /// The wake ladder is untouched: it is a separate engine with its own toggle.
  bool _mustAlwaysSpeak(Announcement announcement) {
    if (announcement.kind == AnnouncementKind.overshoot) return true;
    final journey = _journey;
    if (journey == null) return true;
    if (announcement.stationId == journey.destinationStationId) return true;
    return journey.interchanges.any(
      (interchange) => interchange.stationId == announcement.stationId,
    );
  }

  /// Whether the rider wants to be woken ON THIS RIDE.
  ///
  /// True unless they say otherwise, and deliberately NOT a setting: it resets
  /// at every Start, because a remembered "off" is how somebody misses their
  /// stop in October having switched it off in August. The service only lives
  /// as long as the ride, so the reset is by construction.
  ///
  /// It exists because the ladder fires whether or not the rider is asleep, so
  /// an awake rider on a short hop had to acknowledge an escalating alarm every
  /// journey. That is not safety, it is a chore, and a chore is what teaches
  /// somebody to ignore the one thing this product sells.
  ///
  /// IT DOES NOT TOUCH ANNOUNCEMENTS. They come from RideProgress and are the
  /// rest of the product; the overshoot net still speaks too. Wake off means
  /// the alarm is off, not the ride.
  bool _wakeEnabled = true;

  /// Whether a real call is in progress, tracked separately from [_wakeEnabled]
  /// because both suspend the ladder and only one of them may resume it.
  bool _inRealCall = false;

  /// Remembers what the engine was last told, and by whom.
  WakeSuspension _wakeSuspension = WakeSuspension();

  /// THE ONE PLACE THAT SUSPENDS OR RESUMES THE LADDER, and the reason it
  /// exists is a bug it makes impossible.
  ///
  /// A real call and the rider's wake toggle both suspend through
  /// `WakeEscalation.onCallStateChanged`, which is the right mechanism: silent,
  /// but not deaf, and re-orienting on the way back. Wired naively, they share
  /// one flag, so a call ENDING while the alarm was switched off would resume
  /// the ladder and re-arm the alarm the rider had deliberately turned off.
  /// That is silent-alarm class in reverse: an alarm nobody asked for, on a
  /// rider who is awake and now trusts the app less.
  ///
  /// So suspension is the OR of the two, resume happens only when both agree,
  /// and neither caller talks to the engine directly.
  void _syncWakeSuspension(DateTime now) {
    // THE RULE ITSELF LIVES IN [WakeSuspension], in its own file, because this
    // class cannot be built in a test and that rule is the half worth testing.
    final next = _wakeSuspension.update(
      inRealCall: _inRealCall,
      wakeEnabled: _wakeEnabled,
    );
    if (next == null) return;
    _handleWakeActions(
      _wakeEscalation?.onCallStateChanged(
            inCall: next.suspended,
            now: now,
            catchUp: next.catchUp,
            byRider: next.byRider,
          ) ??
          const [],
    );
  }

  /// The rider turned the alarm off, or back on, mid-ride.
  void setWakeEnabled(bool enabled) {
    if (_wakeEnabled == enabled) return;
    _wakeEnabled = enabled;
    _log('WAKE ${enabled ? 'armed' : 'DISARMED'} by the rider for this ride.');
    // SPOKEN, because the rider is about to pocket the phone and this is the
    // one switch that decides whether they are woken. A confirmation they can
    // only see is no use to the person the control is for.
    //
    // ORDINARY PRIORITY, never urgent. Urgency belongs to the ladder alone:
    // this line jumping a queue would put a confirmation in front of the
    // station announcement it was queued behind, which is the ordering bug
    // the queue was given a priority to FIX. See [AudioQueue].
    //
    // BEHIND THE NO-OP GUARD ABOVE, so a repeated command says nothing. It is
    // the same guard that made this bug invisible: the toggle never reached
    // this method at all until 16 Sep 2026, and its silence in three ride logs
    // is what proved it.
    unawaited(_speak(_copy.wakeEnabledConfirmation(enabled: enabled)));
    _syncWakeSuspension(DateTime.now());
  }

  /// An acknowledgment from outside the service isolate: the earphone tap
  /// (native media session, forwarded by the UI isolate) or the on-screen
  /// "I'm awake" button.
  /// [source] names which path acked so the log file can tell an earphone tap
  /// from the on-screen button. Logged BEFORE the engine is asked, so a tap
  /// that arrives when no ladder is live still leaves a trace.
  void wakeAck({String? source}) {
    _log('WAKE ack from ${source ?? 'unknown'}.');
    // Only an ack that answers a ladder the rider was actually being ASKED by
    // counts as being woken. A tap when nothing is running is a tap. This
    // reads the mirrored flag, which now follows isAsking, so an ack given
    // while a call has the alarm on vibration counts like any other.
    if (_wakeLadderLive) {
      _wakeAnsweredThisRide = true;
      final target = _wakeEscalation?.targetStationId;
      final chain = _journey?.chain ?? const <Station>[];
      final reached = _rideProgress?.reachedIndex ?? -1;
      if (target != null) {
        onAlarmAnswered?.call(
          target,
          reached >= 0 && reached < chain.length ? chain[reached].id : null,
        );
      }
    }
    _handleWakeActions(
      _wakeEscalation?.acknowledge(DateTime.now()) ?? const [],
    );
  }

  /// Maps the wake engine's decisions onto the proven hardware paths, and
  /// mirrors the ladder's live state out to the UI (media session,
  /// "I'm awake" button) and the iOS audio-session hold.
  void _handleWakeActions(List<WakeAction> actions) {
    for (final action in actions) {
      switch (action) {
        case WakeNote(:final message):
          // Log only. The engine uses this to record a decision that makes NO
          // sound, which is the only kind a ride log cannot otherwise show.
          _log(message);
        case Speak(:final text, :final whenNoEarphoneAck):
          if (whenNoEarphoneAck != null && Platform.isIOS) {
            _holdCheckIn(text, whenNoEarphoneAck);
          } else {
            _speakWakeLine(text);
          }
        case Tone(:final volume):
          _log('WAKE tone ${volume.toStringAsFixed(1)}.');
          _wakeToneVolume = volume;
          // The alarm loop is our own audio for as long as it runs. Without
          // this the tone's own contention comes back as "the rider took a
          // call" and stands the ladder down mid-climb, which is exactly how
          // the 22 Jul iPhone leg went 0.3 -> 0.6 -> silence, twice, into the
          // rider's destination. The clip and speak paths were already
          // covered; the tone never was, on either platform.
          _selfInterruption.noteSustainedOwnAudioStarted(DateTime.now());
          unawaited(_wakeOutput?.ensureToneAt(volume));
        case StopTone():
          _wakeToneVolume = null;
          _selfInterruption.noteSustainedOwnAudioEnded();
          unawaited(_wakeOutput?.stopTone());
        case Vibrate():
          // NOT awaited, and on iOS that now matters: the burst holds the
          // future open for 800 ms while it spaces its buzzes, and the rest
          // of this ladder's actions must not queue behind a vibration.
          unawaited(_wakeOutput?.vibrate());
        case HardStop():
          _log('WAKE hard stop: ceiling reached, ladder given up.');
          _wakeToneVolume = null;
          // The engine always pairs StopTone with HardStop when a tone was
          // playing, so this clear is redundant today. It stays because the
          // cost of the two disagreeing one day is a flag stuck up for the
          // rest of the ride, and clearing twice costs nothing.
          _selfInterruption.noteSustainedOwnAudioEnded();
          unawaited(_wakeOutput?.stopTone());
      }
    }

    // isAsking, NOT isLadderLive, and the difference is a control the rider can
    // reach. A call moves the alarm to vibration and takes the audio ladder
    // down with it, so keying the notification button and the alert screen on
    // liveness would remove the only way to answer at the moment the phone is
    // buzzing in a pocket. See WakeEscalation.isAsking.
    final live = _wakeEscalation?.isAsking ?? false;
    final rung = _wakeEscalation?.rung ?? 0;
    // THE RUNG IS PART OF THE CHANGE, not just liveness. The wake alert screen
    // steps its glow with the sound, and a ladder that climbs from rung 1 to 3
    // never changes `live`, so anything keyed on liveness alone would hold the
    // quietest glow through the loudest alarm. Same shape as the wind-down
    // deadline: the flag is not the state.
    if (live != _wakeLadderLive || rung != _wakeLadderRung) {
      final changedLive = live != _wakeLadderLive;
      _wakeLadderLive = live;
      _wakeLadderRung = rung;
      // Remembered for the whole ride: wake success is measured over the rides
      // where the alarm actually had to work, and a ride the rider slept
      // through cannot be told from one they stayed awake for without this.
      if (live) {
        _wakeArmedThisRide = true;
        final target = _wakeEscalation?.targetStationId;
        if (target != null) onAlarmRang?.call(target);
      }
      if (changedLive) {
        _log('WAKE ladder ${live ? 'live' : 'stood down'}.');
        if (!live) {
          // A rider who answers inside the hold has nothing left to be asked.
          _takeHeldCheckIn();
          _wakeTestCeilingAt = null;
          _wakeTestCeiling = null;
          // Second belt on the iOS burst. WakeAlertOutput.stopTone already
          // cancels it, and every stand-down the engine can reach today pairs
          // with a StopTone, but an ack inside the check-in window emits none
          // (there is no tone yet to stop). Nothing emits Vibrate that early
          // now; if anything ever does, the failure would be a burst buzzing
          // at a rider who has already said they are awake, which is the one
          // outcome this feature must never produce.
          _wakeOutput?.cancelVibration();
          unawaited(_releaseLadderAudio());
        }
        // Pocket Pulse DROPS while a ladder is live, and does not catch up when
        // it stands down. Fed from here rather than sniffed from a flag so the
        // two can never disagree about whether an alarm is sounding.
        _handlePulseActions(
          _pocketPulse?.onWakeLadder(live, DateTime.now()) ?? const [],
        );
      }
      onWakeLadderLive?.call(
        live,
        rung,
        _wakeEscalation?.isClimbing ?? true,
        _wakeEscalation?.targetStationId,
      );
    }
  }

  /// Debug-only: drives the REAL wind-down path end to end at the bench,
  /// with no train. Feeds the engine the destination arrival, then two
  /// synthetic walking-speed fixes just outside the fence, exactly what a
  /// real platform exit produces. Everything downstream is live: countdown
  /// line, notification buttons, Extend, and the auto-off teardown 60
  /// seconds later.
  Future<void> testWindDown() async {
    final windDown = _windDown;
    final journey = _journey;
    if (windDown == null || journey == null) {
      _log('WIND_DOWN test ignored: no ride is running.');
      return;
    }
    _log('WIND_DOWN test requested.');
    final destination = journey.chain.firstWhere(
      (s) => s.id == journey.destinationStationId,
    );
    final now = DateTime.now();
    // The arrival itself, which the real path fires beside the announcement.
    // Without it this bench skipped straight to the countdown and never
    // exercised what a rider gets first: Screen 5 opens on the ARRIVAL, minutes
    // before any countdown exists.
    onDestinationReached?.call();
    _handleWindDownActions(
      windDown.onStationEvent(
        Announcement(
          stationId: destination.id,
          kind: AnnouncementKind.arrival,
          text: 'Wind-down test arrival.',
        ),
        now,
      ),
    );
    // The alight dwell first: the train standing at the platform (inside
    // the fence, walking speed). Exit fixes count for nothing without it.
    _handleWindDownActions(
      windDown.onFix(
        lat: destination.lat,
        lng: destination.lng,
        accuracyM: 10,
        speedMps: 0.3,
        now: now,
      ),
    );
    // Then a WALK, simulated as a walk rather than as a teleport.
    //
    // THIS BENCH COULD NOT START A COUNTDOWN, and had not been able to since
    // the teleport guard landed: it jumped ~700 m with one second between
    // fixes, and WindDown rejects any displacement above `2.5 * elapsed` as a
    // GPS jump rather than a walk (the 20 Jul lone 6.2 m/s reading). So the
    // button armed the exit watch and stopped, and every countdown state below
    // it was unreachable from the desk. Found 4 Aug 2026 while wiring Screen 5,
    // by reading the ride log instead of the screen.
    //
    // 2 m/s, a fix every 10 s: inside the 12 s continuity gap so the streak
    // never breaks and the anchor is never re-set, past 150 m by 80 s, and far
    // under the 4 m/s recession that would disarm this as a departing train.
    for (var i = 1; i <= 9; i++) {
      final walkedM = 20.0 * i;
      _handleWindDownActions(
        windDown.onFix(
          lat: destination.lat + walkedM / 111000.0,
          lng: destination.lng,
          accuracyM: 10,
          speedMps: 2.0,
          now: now.add(Duration(seconds: 10 * i)),
        ),
      );
    }
  }

  /// Ends the ride. [reason] is written to the ride log before the farewell.
  ///
  /// The farewell line is byte-identical whether the app decided to end or
  /// the rider held the button, and on the 22 Jul ride that ambiguity had me
  /// read two manual ends as a slow auto-off and report a wind-down tail that
  /// never existed. A log that records outcomes but not causes cannot be
  /// audited. Same lesson as the wake ack source (bb19b39) and the wind-down
  /// notes: say WHY, at the moment it happens.
  ///
  /// [reason] is required on purpose. A default would let a future call site
  /// produce exactly the unauditable "the ride ended, no idea why" line this
  /// parameter was added to abolish.
  Future<void> stop({required String reason}) async {
    _log('Journey ending: $reason.');
    // Sent FIRST, before the teardown below clears the state it describes, and
    // not awaited HERE: a slow or unreachable analytics endpoint must never
    // hold up the end of a ride. Silent and cost-free when the rider has opted
    // out or no key is compiled in.
    //
    // The future is kept rather than dropped, and it is waited for at the
    // BOTTOM of this method, because `trackRideEnded` only writes the event to
    // disk. Dropping it raced that write against the isolate's death. See the
    // flush below.
    final ended = _analytics.trackRideEnded(
      outcome: _rideOutcome,
      wakeArmed: _wakeArmedThisRide,
      wakeAnswered: _wakeAnsweredThisRide,
    );
    // The engine dies first so nothing re-starts the tone mid-teardown; a
    // ride ended mid-ladder must also release the UI's media session.
    _wakeEscalation = null;
    // A check-in still waiting for the iPhone's answer goes with it, or it would
    // speak over the goodbye. This used to happen after the goodbye.
    _takeHeldCheckIn();
    _wakeTestCeilingAt = null;
    _wakeTestCeiling = null;
    _wakeToneVolume = null;
    // stop() tears the tone down directly rather than through a StopTone
    // action, so the sustained flag has to be cleared by hand here. A flag
    // left set would outlive the ride and make the NEXT one ignore a real
    // call, which is the one failure mode this whole filter must not cause.
    _selfInterruption.noteSustainedOwnAudioEnded();
    // EVERY STEP OF THIS TEARDOWN IS BOUNDED. One that threw used to skip the
    // rest, and the last of the rest is what takes the notification down.
    await _step('stop tone', () async => _wakeOutput?.stopTone());
    await _step('close tone', () async => _wakeOutput?.dispose());
    _wakeOutput = null;
    _pulseOutput = null;
    _pocketPulse = null;
    if (_wakeLadderLive) {
      _wakeLadderLive = false;
      _wakeLadderRung = 0;
      onWakeLadderLive?.call(false, 0, true, null);
    }

    // A manual End mid-countdown must not leave phantom wind-down buttons.
    _windDown = null;
    _rideTimeout = null;
    _rideHealth = null;
    // The next ride starts with no opinion about where its rider gets off.
    _alightStationId = null;
    if (_windDownLive) {
      _windDownLive = false;
      _windDownEndsAt = null;
      onWindDownLive?.call(false, null, WindDown.countdown);
    }

    // The goodbye must speak BEFORE teardown (after _tts.stop() nothing
    // can), and it is awaited so onDestroy keeps the isolate alive until it
    // finishes. Bounded: a hung TTS engine must never wedge the service in
    // its dying moments, so on timeout the teardown just proceeds and cuts
    // the speech off.
    if (Platform.isAndroid) {
      // The Android plugin honors awaitSpeakCompletion ONLY in QUEUE_FLUSH
      // mode; under the ride's QUEUE_ADD it returns at once, so the await
      // below was a no-op and _tts.stop() cut the farewell 100ms in on
      // every 15 Jul bench run. The ride is over and nothing is worth
      // queueing behind, so switch back to flush for this last utterance.
      await _step('voice queue', () => _tts.setQueueMode(0));
    }
    final farewell = FixedLine.farewell.render(language: _language);
    _log('SPEAK farewell: $farewell');
    await _speak(
      farewell,
    ).timeout(const Duration(seconds: 8), onTimeout: () {});

    Geofencing.instance.removeGeofenceStatusChangedListener(_onStatusChanged);
    Geofencing.instance.removeGeofenceErrorCallbackListener(_onGeofenceError);
    await _step('stop geofences', Geofencing.instance.stop);
    await _step('stop location', () async => _rawLocationSub?.cancel());
    _rawLocationSub = null;
    await _step('stop call signal', () async => _interruptionSub?.cancel());
    _interruptionSub = null;
    await _step('stop voice', _tts.stop);
    // Hands audio focus back, in case Stop was pressed mid-announcement.
    await _step('release audio', () async => _session?.setActive(false));
    _session = null;
    _rideProgress = null;
    // Reset with the engine it tracks. A second ride on a service that already
    // ran one would otherwise inherit a high water mark and never publish its
    // early stations, which is the same shape as the sustained-flag leak.
    _lastPublishedIndex = -1;
    _lastPublishedAtStation = false;
    _journey = null;
    // THE RIDE IS OVER AND THE EVENT THAT DESCRIBES IT HAS NOT LEFT THE PHONE.
    // The 10 Sep 2026 bug, told in full on `Analytics.tickFor`. Short version:
    // this isolate is destroyed seconds after this method returns, and the SDK
    // only sends on a timer.
    //
    // LAST, ON PURPOSE. Everything above either speaks to the rider or releases
    // something the next ride needs, and none of it may queue behind counting.
    // One budget of `Analytics.drainLimit` covers the disk write and the send
    // together, and on timeout the event is still on disk for the next ride,
    // which is the old behaviour rather than a new failure.
    // AND IT SAYS SO IN THE LOG, since 15 Sep 2026. Before this line the whole
    // telemetry path was invisible to a ride log, so when the 14 Sep iOS rides
    // went missing from the dashboard the only evidence at the desk was the
    // gap between two unrelated log lines. A ride should be able to answer
    // "did the event leave the phone" by itself.
    _log(
      await _analytics.awaitQueueDrain(queued: ended).then((r) => r.logLine),
    );
    _log('Geofence chain stopped.');
    _logFile = null;
  }

  /// One file per Travel Mode session, on Android under the app's
  /// external files dir (`Android/data/<package>/files`), pullable with
  /// `adb pull` with no extra storage permission needed. Survives even if
  /// the on-screen log list is lost to Activity recreation during a long
  /// backgrounded ride.
  Future<File> _createLogFile() async {
    final dir = Platform.isAndroid ? await getExternalStorageDirectory() : null;
    final base = dir ?? await getApplicationDocumentsDirectory();
    final stamp = DateTime.now().toIso8601String().replaceAll(
      RegExp(r'[:.]'),
      '-',
    );
    final file = await File(
      '${base.path}/geofence_log_$stamp.txt',
    ).create(recursive: true);
    _guard('old logs', () => RideLogExport.pruneOldLogs(base));
    return file;
  }

  Future<void> _onStatusChanged(
    GeofenceRegion region,
    GeofenceStatus status,
    Location location,
  ) async {
    if (status != GeofenceStatus.enter) {
      return;
    }

    final isApproach = region.id.endsWith(_approachSuffix);
    final stationId = isApproach
        ? region.id.substring(0, region.id.length - _approachSuffix.length)
        : region.id;
    // A stale event for a fence this journey does not own (regions from a
    // previous ride racing a stop/start) must not throw here: an uncaught
    // error inside the service isolate takes the whole ride down. Note
    // firstWhere throws on no match, so a null check on it guards nothing.
    final chain = _journey?.chain;
    if (chain == null) {
      return;
    }
    final index = chain.indexWhere((s) => s.id == stationId);
    if (index == -1) {
      return;
    }
    final station = chain[index];

    // Logged for native-vs-backstop comparison only. RideProgress (fed by the
    // raw location stream in _onRawLocation) is the single source of spoken
    // announcements now, so the native ENTER no longer speaks.
    _log(
      'ENTER ${isApproach ? 'APPROACH' : 'ARRIVE'} ${station.name} (native) '
      '(fix ${location.latitude.toStringAsFixed(5)}, '
      '${location.longitude.toStringAsFixed(5)}, '
      'accuracy ${location.accuracy.toStringAsFixed(0)}m)',
    );
  }

  Future<void> _onRawLocation(fl.Location location) async {
    _locationRecovery.onFix();
    _guard('fix to the screen', () => onRawFix?.call(location));
    _log(
      'FIX lat ${location.latitude.toStringAsFixed(5)}, '
      'lng ${location.longitude.toStringAsFixed(5)}, '
      'accuracy ${location.accuracy.toStringAsFixed(0)}m, '
      'speed ${location.speed.toStringAsFixed(1)}m/s, '
      'heading ${location.heading.toStringAsFixed(0)}, '
      'mock ${location.isMock}, '
      'speed accuracy ${location.speedAccuracy.toStringAsFixed(1)}',
    );

    // RideProgress, fed by every raw fix, is the single source of spoken
    // announcements: it still fires a station the native geofence engine
    // jumped or a blackout hid (see ride_progress.dart).
    var announcements = const <Announcement>[];
    _guard('ride progress', () {
      announcements =
          _rideProgress?.onFix(
            lat: location.latitude,
            lng: location.longitude,
            accuracyM: location.accuracy,
          ) ??
          const [];
    });

    // THE WAKE LADDER IS TOLD WHERE THE TRAIN IS, not just where it is going.
    // Its cursor walks the critical stations in order and only ever advanced
    // when a ladder RESOLVED, so a ride that starts or resumes past an
    // interchange kept a ladder that could never arm and never reached the
    // rider's stop. That is what cost Churchgate its alarm on 28 Aug 2026 after
    // an OS kill and a resume. RideProgress is the one projector, so it is what
    // answers "where is the train": see WakeEscalation.localize.
    _guard(
      'wake position',
      () => _handleWakeActions(
        _wakeEscalation?.localize(_rideProgress?.reachedIndex ?? -1) ??
            const [],
      ),
    );

    // ONE definition of "usable", RideProgress's own accuracy ceiling, read off
    // the engine rather than copied. A second copy of that number here would
    // drift the day it is tuned, and the two would disagree about whether the
    // stream is healthy while the chain refused to move.
    _guard(
      'ride health',
      () => _handleHealthActions(
        _rideHealth?.onFix(
              DateTime.now(),
              usable: location.accuracy <= (_rideProgress?.maxAccuracyM ?? 150),
              lat: location.latitude,
              lng: location.longitude,
            ) ??
            const [],
      ),
    );

    // Position, published on CHANGE only. Sits here rather than inside the
    // announcement loop because the chain can advance without speaking (a
    // catch-up that resolves to a station already announced), and Screen 4 must
    // still move.
    // AT the station or PAST it travels with the index, because it changes
    // without the index changing: a train sits in Vithalwadi for a minute and
    // then leaves, and reachedIndex is the same number throughout. Publishing
    // on the index alone would freeze the screen on whichever of the two
    // states happened to be true when the train arrived.
    final reached = _rideProgress?.reachedIndex;
    final atStation = _rideProgress?.atReachedStation ?? false;
    if (reached != null &&
        (reached != _lastPublishedIndex ||
            atStation != _lastPublishedAtStation)) {
      _lastPublishedIndex = reached;
      _lastPublishedAtStation = atStation;
      _guard('progress', () => onProgress?.call(reached, atStation));
    }

    final now = DateTime.now();
    for (final announcement in announcements) {
      // The SPEAK line's format is load-bearing: replay_ride.dart parses it.
      _log(
        'SPEAK ${announcement.kind.name} ${announcement.stationId}: '
        '${announcement.text}',
      );
      // THE VOICE IS WITHHELD, NEVER THE EVENT, and that distinction is the
      // whole of this feature. WakeEscalation reads these same announcements to
      // know where the train is, WindDown reads them to know the ride arrived,
      // and RideProgress ratchets on them. Suppressing the ANNOUNCEMENT rather
      // than the speech would silence the alarm along with the commentary,
      // which is the exact opposite of what the row promises.
      //
      // The SPEAK line stays and a second line records the withholding, the
      // same shape the audio-interruption path already uses: replay_ride.dart
      // parses SPEAK lines to reconstruct a ride, and a dropped one would
      // change how old logs replay.
      _guard('announcement', () {
        if (!_announceEveryStation && !_mustAlwaysSpeak(announcement)) {
          _log('SPEAK withheld: announce-every-station is off.');
        } else {
          final clip = _clipForAnnouncement(announcement);
          if (clip != null) {
            _enqueueClip(clip, floorText: announcement.text);
          } else {
            unawaited(_speak(announcement.text));
          }
        }
      });

      if (announcement.kind == AnnouncementKind.arrival &&
          announcement.stationId == _journey?.destinationStationId) {
        _destinationAnnounced = true;
        _guard('arrival', () => onDestinationReached?.call());
      }
      // The failure the whole product exists to prevent, and the one outcome
      // that must never be lost in an "ended early" bucket.
      if (announcement.kind == AnnouncementKind.overshoot) _overshot = true;

      _guard(
        'wind-down',
        () => _handleWindDownActions(
          _windDown?.onStationEvent(announcement, now) ?? const [],
        ),
      );
      _guard(
        'wake alarm',
        () => _handleWakeActions(
          _wakeEscalation?.onStationEvent(announcement, now) ?? const [],
        ),
      );
      // The ride is provably moving. Approach and arrival for one station are
      // both crossings here; the engine drops the near-zero segment between
      // them rather than letting it drag the median down.
      //
      // The two facts it cannot work out for itself come from the JOURNEY, and
      // both were found by replaying the six real logs through it: an
      // interchange is an eighteen minute gap that is not a stall (18 Jul,
      // Thane), and after the destination or an overshoot pin there are no more
      // stations to cross at all (22 Jul, walking home from Shahad).
      final journey = _journey;
      _guard(
        'ride health',
        () => _handleHealthActions(
          _rideHealth?.onStationPassed(
                now,
                stationId: announcement.stationId,
                changeHere:
                    journey?.isChangeStation(announcement.stationId) ?? false,
                endsWatch:
                    announcement.kind == AnnouncementKind.overshoot ||
                    (announcement.kind == AnnouncementKind.arrival &&
                        announcement.stationId ==
                            journey?.destinationStationId),
              ) ??
              const [],
        ),
      );
    }

    _guard(
      'wind-down',
      () => _handleWindDownActions(
        _windDown?.onFix(
              lat: location.latitude,
              lng: location.longitude,
              accuracyM: location.accuracy,
              speedMps: location.speed,
              now: now,
            ) ??
            const [],
      ),
    );
    _guard(
      'wake alarm',
      () => _handleWakeActions(
        _wakeEscalation?.onFix(
              lat: location.latitude,
              lng: location.longitude,
              accuracyM: location.accuracy,
              speedMps: location.speed,
              now: now,
            ) ??
            const [],
      ),
    );
  }

  /// The service's fixed 5 second repeat tick, forwarded by the task
  /// handler. Drives the wind-down countdown and the wake ladder's clock.
  /// Writes the phone's thermal state into the ride log, on change only.
  ///
  /// FIRE AND FORGET, never awaited: the tick drives the wake ladder, the
  /// pulse and the wind-down, and an instrument may not stand in front of any
  /// of them. A reading that arrives late is still a reading; a tick that
  /// waits for one is a ride that stutters.
  ///
  /// See ThermalGateway for why this number is worth a line in the log at all.
  void _noteThermalState(DateTime now) {
    final askedAt = _thermalAskedAt;
    if (askedAt != null && now.difference(askedAt) < _thermalInterval) return;
    _thermalAskedAt = now;
    unawaited(
      _thermal.read().then((state) {
        if (state == null || state == _lastThermal) return;
        final from = _lastThermal;
        _lastThermal = state;
        _log(
          from == null
              ? 'THERMAL ${state.name}'
              : 'THERMAL ${from.name} -> ${state.name}',
        );
      }),
    );
  }

  /// When the ride's 5 second clock last ran.
  DateTime? _lastTickAt;

  /// THE ONLY PROOF THAT A PHONE FROZE US. Some makers pause an app in a pocket
  /// and let it go again later: nothing is killed, so nothing else in the log
  /// shows it, and the rider only knows that a station was never spoken.
  void _notePause(DateTime now) {
    final last = _lastTickAt;
    _lastTickAt = now;
    if (last == null) return;
    final gap = now.difference(last);
    if (gap > const Duration(seconds: 20)) {
      _log('CLOCK the phone paused the ride for ${gap.inSeconds} s.');
    }
  }

  void onTick(DateTime now) {
    _guard('clock', () => _notePause(now));

    _guard('thermal', () => _noteThermalState(now));

    _guard('location recovery', () {
      if (_journey != null && _locationRecovery.onTick(now)) {
        unawaited(_reopenLocation());
      }
    });

    // A call that ends tells nobody without audio focus, and neither does one
    // that was running before the alarm, so the phone is asked on every tick.
    // See [AndroidCallWatch] and [WakeEscalation.onPhoneMode].
    _guard('call state', () {
      if (Platform.isAndroid && _wakeEscalation != null) {
        unawaited(_readCallMode());
      }
    });

    _guard(
      'wind-down',
      () => _handleWindDownActions(_windDown?.onTick(now) ?? const []),
    );

    _guard(
      'ride health',
      () => _handleHealthActions(_rideHealth?.onTick(now) ?? const []),
    );

    // isAsking, NOT isLadderLive: an alarm that a call has moved to vibration
    // is still an alarm, and the four-hour end must not cut it off.
    _guard(
      'ride timeout',
      () => _handleTimeoutActions(
        _rideTimeout?.onTick(
              now,
              wakeLadderLive: _wakeEscalation?.isAsking ?? false,
              windDownLive: _windDownLive,
            ) ??
            const [],
      ),
    );

    // Pocket Pulse rides the tick the other engines already use. `announcerBusy`
    // is passed rather than held, because it is a fact about right now: TTS
    // queued or speaking, or a clip queued or playing.
    _guard(
      'pocket pulse',
      () => _handlePulseActions(
        _pocketPulse?.onTick(
              now,
              announcerBusy: _pendingSpeaks > 0 || _pendingClips > 0,
            ) ??
            const [],
      ),
    );

    // Bench-test safety net: synthesize the ceiling arrival the missing
    // train would have produced, through the same real engine path.
    final testCeilingAt = _wakeTestCeilingAt;
    if (testCeilingAt != null && !now.isBefore(testCeilingAt)) {
      _wakeTestCeilingAt = null;
      final ceiling = _wakeTestCeiling;
      _wakeTestCeiling = null;
      if (ceiling != null && (_wakeEscalation?.isLadderLive ?? false)) {
        _log('WAKE test: timeout, synthesizing ceiling at ${ceiling.name}.');
        _handleWakeActions(
          _wakeEscalation!.onStationEvent(
            Announcement(
              stationId: ceiling.id,
              kind: AnnouncementKind.arrival,
              text: 'Wake test ceiling.',
            ),
            now,
          ),
        );
      } else if (_wakeEscalation?.isLadderLive ?? false) {
        // No station past the target (terminus destination): stand the
        // bench ladder down as if acknowledged rather than blast forever.
        _log('WAKE test: timeout with no ceiling station, standing down.');
        _handleWakeActions(_wakeEscalation!.acknowledge(now));
      }
    }

    _guard(
      'wake alarm',
      () => _handleWakeActions(_wakeEscalation?.onTick(now) ?? const []),
    );

    // The tone watchdog (15 Jul iOS bench: TTS finishing could kill the
    // shared session and the looping tone with it, leaving ~13 silent
    // seconds until the next rung restarted it). Re-asserting the tone at
    // the current rung volume every tick caps any gap at ~5 seconds.
    final toneVolume = _wakeToneVolume;
    if (_wakeLadderLive && toneVolume != null) {
      unawaited(_wakeOutput?.ensureToneAt(toneVolume));
    }
  }

  /// [End now], from the notification button or the debug screen.
  void windDownEndNow() {
    _log('WIND_DOWN End now pressed.');
    _handleWindDownActions(_windDown?.endNow(DateTime.now()) ?? const []);
  }

  /// [Extend 10 min], from the notification button or the debug screen.
  void windDownExtend() {
    _log('WIND_DOWN Extend pressed.');
    _handleWindDownActions(_windDown?.extend(DateTime.now()) ?? const []);
  }

  /// Turns the pulse engine's decisions into sound and log lines.
  ///
  /// Fire and forget: a chime that fails is a chime that is missed, and must
  /// never be able to disturb the ride that asked for it.
  void _handlePulseActions(List<PulseAction> actions) {
    final output = _pulseOutput;
    for (final action in actions) {
      switch (action) {
        case PulseChime():
          if (output == null) continue;
          // LOGGED, despite being the most frequent event in a ride. A 45 s
          // crowd-mode ride writes about 120 of these into a file that already
          // holds thousands of FIX lines, and without them a rider reporting
          // "the pulse stopped" leaves nothing to read. Same rule the rest of
          // this service follows: silence has no cause in a log.
          _log('PULSE chime.');
          unawaited(_chimeThroughSession(output));
          if (_pulseVibrate) unawaited(output.buzz());
        case PulseNote(:final reason):
          // Uppercase prefix, like every other line in this file. The engine
          // writes "pulse suppressed: ..." in prose; the log wants "PULSE ...".
          // Ride logs are read under pressure and a lowercase outlier is the
          // line the eye skips.
          _log(
            reason.startsWith('pulse ')
                ? 'PULSE ${reason.substring(6)}'
                : 'PULSE $reason',
          );
      }
    }
  }

  /// GPS_LOST and STALL. Notices, so the only thing that ever happens here is a
  /// sentence and a log line.
  void _handleHealthActions(List<RideHealthAction> actions) {
    for (final action in actions) {
      switch (action) {
        case RideHealthSpeak(:final text):
          unawaited(_speak(text));
        case RideHealthNote(:final reason):
          _log('HEALTH $reason.');
        case RideHealthWrongWay(:final stationId):
          _guard('wrong way', () => onWrongWay?.call(stationId));
      }
    }
  }

  /// The four-hour backstop's actions. It ends the ride down the SAME path the
  /// wind-down auto-off uses, so there is one teardown, not two.
  void _handleTimeoutActions(List<RideTimeoutAction> actions) {
    for (final action in actions) {
      switch (action) {
        case RideTimeoutSpeak(:final text):
          _log('TIMEOUT speaking the four-hour warning.');
          unawaited(_speak(text));
        case RideTimeoutEnd():
          _log('TIMEOUT ending Travel Mode.');
          _timedOut = true;
          onAutoOff?.call();
        case RideTimeoutNote(:final reason):
          _log('TIMEOUT $reason.');
      }
    }
  }

  void _handleWindDownActions(List<WindDownAction> actions) {
    for (final action in actions) {
      switch (action) {
        case WindDownSpeak(:final text):
          _log('SPEAK wind-down: $text');
          unawaited(_speak(text));
        case WindDownEnd():
          _log('WIND_DOWN ending Travel Mode.');
          onAutoOff?.call();
        case WindDownNote(:final reason):
          _log('WIND_DOWN $reason.');
      }
    }
    // Where the rider is getting off, published on change. It is set to the
    // destination when WindDown is built and moves exactly once, at an
    // overshoot pin, so on a ride that goes to plan this fires once at the
    // start and never again.
    final alight = _windDown?.alightStationId;
    if (alight != null && alight != _alightStationId) {
      final moved = _alightStationId != null;
      _alightStationId = alight;
      if (moved) {
        _log('WIND_DOWN alighting at $alight now, not the stop picked.');
      }
      onAlightingAt?.call(alight);
    }

    // Mirrors the countdown state out to the notification buttons, the debug
    // screen and Screen 5, only on change.
    //
    // THE DEADLINE IS PART OF THE CHANGE, not just liveness: Extend replaces
    // the deadline while live stays true, and a rider who pressed it must see
    // the ten minutes they asked for.
    final live = _windDown?.isCountingDown ?? false;
    final endsAt = _windDown?.endsAt;
    if (live != _windDownLive || endsAt != _windDownEndsAt) {
      final started = live != _windDownLive;
      _windDownLive = live;
      _windDownEndsAt = endsAt;
      if (started) {
        _log('WIND_DOWN countdown ${live ? 'started' : 'stopped'}.');
      }
      onWindDownLive?.call(
        live,
        endsAt,
        _windDown?.window ?? WindDown.countdown,
      );
    }
  }

  void _onRawLocationError(Object error, StackTrace stackTrace) {
    _log('Raw location stream error: $error');
    _locationRecovery.onTrouble(DateTime.now());
  }

  void _onGeofenceError(Object error, StackTrace stackTrace) {
    _log('Geofencing error: $error');
  }

  /// How this ride finished, in the four words analytics is allowed to know.
  ///
  /// ORDER MATTERS. An overshoot outranks an arrival because a ride can do
  /// both: the destination is announced, the rider sleeps through it, and the
  /// pin fires a stop later. Reporting that as "arrived" would count the
  /// product's central failure as its central success, and the wake success
  /// bar would read 100 percent on a ride that missed the stop.
  RideOutcome get _rideOutcome {
    if (_overshot) return RideOutcome.overshot;
    if (_destinationAnnounced) return RideOutcome.arrived;
    if (_timedOut) return RideOutcome.timeout;
    return RideOutcome.endedEarly;
  }

  void _log(String message) {
    dev.log(message, name: 'GeofenceChain');
    onLog(message);
    // A LOG LINE MAY NEVER COST THE RIDE. Every fix writes one before anything
    // else happens, so a write that throws (the phone is full) stopped every
    // engine behind it, the wake alarm included, for as long as it stayed full.
    try {
      _logFile?.writeAsStringSync(
        '${DateTime.now().toIso8601String()} $message\n',
        mode: FileMode.append,
        flush: true,
      );
    } on FileSystemException {
      // Tried again on the next line. Storage can come back mid-ride.
    }
  }
}
