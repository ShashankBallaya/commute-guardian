import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../foreground/geofence_task_handler.dart';
import '../foreground/practice_task_handler.dart';
import '../models/app_settings.dart';
import 'alarm_volume_answer.dart';
import 'arrival_estimate.dart';
import 'audio_output_gateway.dart';
import 'wind_down.dart';

/// One thing that happened on the other side of the isolate boundary.
///
/// The service isolate sends untyped maps (see [GeofenceTaskHandler]); these
/// are what those maps mean. Parsing lives in [parseServiceData], which is
/// pure and therefore testable without a plugin.
sealed class ServiceEvent {
  const ServiceEvent();
}

/// A line for the debug log. Either echoed from the ride log by the service,
/// or generated on this side by the client for something only the UI can see
/// (a media button arriving, a native call failing).
class ServiceLogged extends ServiceEvent {
  const ServiceLogged(this.message);
  final String message;
}

/// The rider pressed play/pause on their earphones while we owned the buttons.
/// The service gets the same press on its own path; this is for a screen that
/// has no ride behind it.
class MediaButtonPressed extends ServiceEvent {
  const MediaButtonPressed();
}

/// What the locked-phone test says about itself: see practice_task_handler.
class PracticeReported extends ServiceEvent {
  const PracticeReported(this.state);
  final String state;
}

/// The wake ladder started or finished asking to be acknowledged.
class WakeLadderChanged extends ServiceEvent {
  const WakeLadderChanged(
    this.live, {
    this.rung = 0,
    this.climbing = true,
    this.stationId,
  });
  final bool live;

  /// Which rung the ladder is on, 1-based, 0 when nothing is live. Drives the
  /// alert screen's glow, which steps with the sound.
  final int rung;

  /// False once the ladder is at full volume and holding.
  final bool climbing;

  /// The station it is ringing for, which is not always the destination.
  final String? stationId;
}

/// The post-arrival auto-off countdown started or stopped.
class WindDownChanged extends ServiceEvent {
  const WindDownChanged(
    this.live, {
    this.endsAt,
    this.window = WindDown.countdown,
  });
  final bool live;

  /// When Travel Mode ends by itself, null when nothing is counting. Screen 5
  /// shows this to the rider, so it travels rather than being guessed.
  final DateTime? endsAt;

  /// The window [endsAt] was set from: 60 s normally, 10 minutes after Extend.
  final Duration window;
}

/// The service asked for one short vibration. iOS ONLY, and a BENCH: Android
/// buzzes inside the service isolate with the vibration package and needs no
/// hop at all. See AppDelegate's "vibrate" case for what is being tested.
class VibrateCommanded extends ServiceEvent {
  const VibrateCommanded();
}

/// iOS only: play or stop the ladder tone natively. audioplayers' loop dies
/// under the seized session, so AppDelegate owns the tone there.
class ToneCommanded extends ServiceEvent {
  const ToneCommanded(this.command, this.volume);
  final String command;
  final double volume;
}

/// The ride reached a further station along the chain. Screen 4 is drawn from
/// this, and it comes from the service's own RideProgress so the chain has one
/// projector rather than two that can disagree.
class RideProgressed extends ServiceEvent {
  const RideProgressed(this.reachedIndex, {this.atStation = false});

  /// Index into the journey chain, or -1 before the first station.
  final int reachedIndex;

  /// Standing IN that station rather than past it. Fires again with the same
  /// [reachedIndex] when the train pulls out, which is the whole point: the
  /// index does not change when a train leaves a platform.
  final bool atStation;
}

/// The ride reached the destination and said so out loud.
///
/// Distinct from [RideProgressed] hitting the last index: the arrival is what
/// the announcement commits to, and it is what arms WindDown. Screen 5 opens on
/// this.
class DestinationReached extends ServiceEvent {
  const DestinationReached();
}

/// Where the rider is going to get off, which after an overshoot is NOT the
/// station they picked.
///
/// Fires once at the start of every ride (naming the destination) and again
/// only if the rider is carried past it to an overshoot pin. It is its own
/// event rather than a field on [WindDownChanged] because that move changes
/// neither liveness nor the deadline, so anything keyed to those would never
/// hear it.
class AlightingAt extends ServiceEvent {
  const AlightingAt(this.stationId);
  final String stationId;
}

/// The rider reached [stationId], one stop the wrong way, or null once they are
/// back on their route.
class WrongWay extends ServiceEvent {
  const WrongWay(this.stationId, {this.at});
  final String? stationId;
  final DateTime? at;
}

/// The service ended the ride on its own (wind-down auto-off).
class RideEndedByService extends ServiceEvent {
  const RideEndedByService();
}

/// The minutes left to the rider's stop or to the next station changed, or the
/// train was held or let go. See `arrival_estimate.dart`.
class ArrivalEstimated extends ServiceEvent {
  const ArrivalEstimated(this.timing);
  final RideTiming timing;
}

/// The clock times along the line changed. See [RideTimes].
class StationTimesEstimated extends ServiceEvent {
  const StationTimesEstimated(this.times);
  final RideTimes times;
}

/// A GPS fix the service saw. Keeps the "You're near" chip live mid-ride.
class ServiceFix extends ServiceEvent {
  const ServiceFix({
    required this.lat,
    required this.lng,
    required this.accuracyM,
    this.speedMs,
  });
  final double lat;
  final double lng;
  final double accuracyM;

  /// Ground speed in metres per second, or NULL when the platform will not say.
  ///
  /// NULL AND NEVER -1, and this is the whole reason it is nullable. Both
  /// platforms report a negative speed to mean "no reading", and every desk log
  /// this project has is full of `speed -1.0m/s`. A screen that renders that
  /// number shows a train doing minus one, and a screen that clamps it to zero
  /// tells a rider standing on a moving train that they are stopped. Neither is
  /// acceptable, so the sentinel dies HERE, at the boundary, once.
  ///
  /// Carried since 18 Aug 2026 for the speed screen. It was on every fix the
  /// service ever saw and was thrown away at this line.
  final double? speedMs;

  /// The same reading in km/h, which is the only unit a rider thinks in.
  double? get speedKmh => speedMs == null ? null : speedMs! * 3.6;
}

/// What the service isolate persisted about the ride it is running.
///
/// This, not any widget's state, is the truth about a live ride: it is what
/// the service itself read at start. Android recreated the activity mid-ride
/// on 15 Jul and the rebuilt screen showed a blank destination because the UI
/// never asked.
class PersistedRide {
  const PersistedRide({
    required this.originId,
    required this.destinationId,
    this.routeChainIds,
    required this.destinationReached,
    this.reachedIndex = -1,
    this.atStation = false,
    this.startedAt,
    this.startBatteryPct,
    this.rideInFlight = false,
    this.wakeLadderLive = false,
    this.wakeRung = 0,
    this.wakeClimbing = true,
    this.wakeStationId,
    this.windDownLive = false,
    this.windDownEndsAt,
    this.windDownWindow = WindDown.countdown,
    this.alightStationId,
    this.wrongWayStationId,
    this.wrongWayAt,
    this.alarmsRung = 0,
    this.alarmsAnswered = 0,
    this.wokenAtId,
  });

  /// How many stations the alarm rang for on this ride, how many of those the
  /// rider answered, and the last station passed at the latest answer.
  final int alarmsRung;
  final int alarmsAnswered;
  final String? wokenAtId;

  /// When the ride started, or null if no ride is running. The history row is
  /// assembled from here rather than from widget state, so swiping the app out
  /// of recents does not cost the journey its record.
  final DateTime? startedAt;

  /// Battery at ride start, or null when the platform would not say.
  final int? startBatteryPct;

  /// The service believes a ride is in flight. TRUE WITH NO SERVICE RUNNING
  /// MEANS THE RIDE WAS KILLED: see [rideInFlightKey] for the discriminator and
  /// lib/services/ride_resume.dart for what may be done about it.
  final bool rideInFlight;

  final String? originId;
  final String? destinationId;

  /// The chain the rider's chosen route runs along, or null for the ordinary
  /// route. See [routeChainKey]: it is a key handed to
  /// `JourneyPlanner.planAlong`, not a route in itself.
  final List<String>? routeChainIds;

  /// How far along the chain the ride has provably got, or -1 before the first
  /// station. Screen 4 draws itself from this after a process recreation, for
  /// the same reason the destination is read here rather than held in a widget.
  final int reachedIndex;

  /// Standing IN the station at [reachedIndex]. Read back after a process
  /// recreation so a rebuilt Screen 4 draws the platform the rider is on
  /// rather than the gap after it.
  final bool atStation;

  /// True only once the destination arrival announcement actually spoke. An
  /// early End stays false, which is what gates the turnaround origin default
  /// and the history row's reachedDestination.
  final bool destinationReached;

  /// Whether the wake ladder is asking to be acknowledged right now, and
  /// whether the auto-off countdown is running. Read back so a UI that was
  /// recreated or reopened knows an alert it never saw start is still live.
  final bool wakeLadderLive;

  /// The live ladder's rung and whether it is still climbing, read back so a UI
  /// born mid-alarm shows the glow the sound has already reached.
  final int wakeRung;
  final bool wakeClimbing;
  final String? wakeStationId;

  final bool windDownLive;

  /// The live countdown's deadline and the window it was set from. Read back
  /// so Screen 5, born after a process recreation, shows the seconds the rider
  /// really has left rather than a fresh minute it invented.
  final DateTime? windDownEndsAt;
  final Duration windDownWindow;

  /// The station the rider will get off at, or null for the destination they
  /// picked. It differs only after an overshoot, and it is read back here for
  /// the same reason the deadline is: Screen 5 may be opened by a process that
  /// was recreated after the pin was reached.
  final String? alightStationId;

  /// One stop the wrong way, and when they got there. Null on their route.
  final String? wrongWayStationId;
  final DateTime? wrongWayAt;
}

/// Turns one raw payload from the service isolate into the events it carries.
///
/// A single payload can carry several (a fix plus a log line), so this returns
/// a list. Pure on purpose: the parsing is the part worth testing, and it must
/// be testable with no plugin, no isolate and no device.
List<ServiceEvent> parseServiceData(Object data) {
  if (data is! Map<String, dynamic>) return const [];
  final events = <ServiceEvent>[];

  final message = data['message'] as String?;
  if (message != null) events.add(ServiceLogged(message));

  final ladderLive = data['wakeLadderLive'] as bool?;
  if (ladderLive != null) {
    events.add(
      WakeLadderChanged(
        ladderLive,
        rung: (data['wakeRung'] as num?)?.toInt() ?? 0,
        climbing: data['wakeClimbing'] as bool? ?? true,
        stationId: data['wakeStationId'] as String?,
      ),
    );
  }

  final windDownLive = data['windDownLive'] as bool?;
  if (windDownLive != null) {
    final endsAtMs = (data['windDownEndsAtMs'] as num?)?.toInt();
    final windowS = (data['windDownWindowS'] as num?)?.toInt();
    events.add(
      WindDownChanged(
        windDownLive,
        // Absent or zero both mean "nothing is counting". Zero is what the
        // store holds for none, because saveData has no null.
        endsAt: (endsAtMs == null || endsAtMs == 0)
            ? null
            : DateTime.fromMillisecondsSinceEpoch(endsAtMs),
        window: windowS == null
            ? WindDown.countdown
            : Duration(seconds: windowS),
      ),
    );
  }

  final reachedIndex = (data['reachedIndex'] as num?)?.toInt();
  if (reachedIndex != null) {
    events.add(
      RideProgressed(
        reachedIndex,
        atStation: data['atStation'] as bool? ?? false,
      ),
    );
  }

  if (data['arrival'] case final List<Object?> range) {
    events.add(
      ArrivalEstimated((
        arrival: switch (range) {
          [final num from, final num to] => (
            from: from.toInt(),
            to: to.toInt(),
          ),
          _ => null,
        },
        nextMinutes: (data['nextMinutes'] as num?)?.toInt(),
        held: data['held'] == true,
      )),
    );
  }

  if (data['stationTimes'] case final List<Object?> millis) {
    DateTime? time(Object? value) => value is num && value > 0
        ? DateTime.fromMillisecondsSinceEpoch(value.toInt())
        : null;
    final passed = (data['passedIndex'] as num?)?.toInt() ?? -1;
    events.add(
      StationTimesEstimated(
        RideTimes(
          expected: [for (final value in millis) time(value)],
          passedIndex: passed < 0 ? null : passed,
          passedAt: time(data['passedAt']),
          kmLeft: (data['kmLeft'] as num?)?.toDouble(),
        ),
      ),
    );
  }

  final toneCommand = data['toneCommand'] as String?;
  if (toneCommand != null) {
    events.add(
      ToneCommanded(
        toneCommand,
        (data['toneVolume'] as num?)?.toDouble() ?? 1.0,
      ),
    );
  }

  if (data['practice'] case final String state) {
    events.add(PracticeReported(state));
  }
  if (data['vibrate'] == true) {
    events.add(const VibrateCommanded());
  }

  if (data['destinationReached'] == true) {
    events.add(const DestinationReached());
  }

  final alightStationId = data['alightStationId'] as String?;
  if (alightStationId != null && alightStationId.isNotEmpty) {
    events.add(AlightingAt(alightStationId));
  }

  if (data['wrongWayStationId'] case final String id) {
    final at = (data['wrongWayAtMs'] as num?)?.toInt() ?? 0;
    events.add(
      WrongWay(
        id.isEmpty ? null : id,
        at: at <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(at),
      ),
    );
  }

  if (data['rideEnded'] == true) events.add(const RideEndedByService());

  final lat = (data['fixLat'] as num?)?.toDouble();
  final lng = (data['fixLng'] as num?)?.toDouble();
  final accuracyM = (data['fixAccuracyM'] as num?)?.toDouble();
  if (lat != null && lng != null && accuracyM != null) {
    // Speed is OPTIONAL on the wire, unlike the three above. A fix without it
    // is still a fix and must still move the chip, so an older service or a
    // platform that stays silent costs the rider a speed reading and nothing
    // else. Negative means "no reading" on both platforms, and it is converted
    // to null here so no screen downstream ever has to know that.
    final rawSpeed = (data['fixSpeedMs'] as num?)?.toDouble();
    events.add(
      ServiceFix(
        lat: lat,
        lng: lng,
        accuracyM: accuracyM,
        speedMs: rawSpeed == null || rawSpeed < 0 ? null : rawSpeed,
      ),
    );
  }

  return events;
}

/// The UI isolate's one and only door to the service isolate.
///
/// NOTHING else in lib/ outside lib/foreground/ may import
/// flutter_foreground_task or touch the media-ack MethodChannel; a test
/// enforces that (test/isolate_boundary_test.dart). The point is not tidiness.
/// Commands here are FIRE AND FORGET across an isolate boundary, and a design
/// that quietly assumes otherwise fails only on a locked phone in a pocket,
/// which is where every hard bug in this project has lived.
///
/// See docs/design/riverpod-adoption.md. This class deliberately holds no
/// Riverpod: the provider that owns it comes later and owns nothing else.
class RideServiceClient {
  RideServiceClient();

  /// Must run before [runApp], so the isolate port exists when the service
  /// starts sending.
  static void initCommunicationPort() =>
      FlutterForegroundTask.initCommunicationPort();

  /// Carries the wake ladder's earphone-tap acknowledgment. Native side: a
  /// MediaSessionCompat in MainActivity (Android) and MPRemoteCommandCenter in
  /// the AppDelegate (iOS), activated only while a ladder is live so this app
  /// owns media buttons exactly when a tap means "I'm awake" and never longer.
  /// Lives in the UI isolate because that is the engine the native side is
  /// attached to; the ack is forwarded to the service isolate over the same
  /// seam the test buttons use. Best-effort by design: if the OS has killed the
  /// backgrounded activity the tap is lost, and the escalation plus the manual
  /// dismiss remain the guaranteed fallback.
  ///
  /// The channel name must stay byte-identical to the one the native side
  /// registers. A typo here is invisible to every test and breaks the earphone
  /// ack only on a real device.
  static const _mediaAckChannel = MethodChannel('commute_guardian/media_ack');

  final _events = StreamController<ServiceEvent>.broadcast();

  /// Everything arriving from the service isolate, plus the client's own
  /// notes about native calls the UI would otherwise never see.
  Stream<ServiceEvent> get events => _events.stream;

  void _emit(ServiceEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  /// Subscribes to the service isolate and to native media buttons, and
  /// configures the foreground service. Call once, from initState.
  void start() {
    FlutterForegroundTask.addTaskDataCallback(_onReceiveTaskData);
    _mediaAckChannel.setMethodCallHandler(_onMediaAck);
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'geofence_chain',
        channelName: 'Travel Mode',
        channelDescription: 'Announces stations while Travel Mode is active.',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        // ON since 11 Aug 2026, and it had been off since the day the onboarding
        // panel started promising "while a journey runs we keep one notification
        // up. It is how you end a ride or keep tracking a little longer without
        // unlocking the phone." On iOS that was untrue.
        //
        // IT IS NOT MAINLY ABOUT VISIBILITY. The plugin builds real
        // UNNotificationActions from the same buttons this app already sets
        // (BackgroundService.swift setNotificationActions, reading
        // notificationContent.buttons), so turning this on gives iOS the
        // "I'm awake", "End now" and "Extend 10 min" controls it has never had.
        // That is an acknowledgement route which does not need the audio session
        // held exclusively (the 24 Jul finding) and does not die with the UI (the
        // 30 Jul swipe bench). It is the only ack an iPhone has if the rider's
        // music is playing and their earphone tap goes to the music app.
        //
        // HONEST LIMIT: this is not Android's ongoing notification. iOS has no
        // such thing. The rider can swipe it away, and it cannot stop a swipe
        // from the app switcher killing the ride, because iOS terminates the
        // process (confirmed on device 11 Aug, and in the plugin's
        // applicationWillTerminate, which is a shutdown hook with a five second
        // grace). A Live Activity is the real answer and needs a widget
        // extension target; it is Phase 3 work.
        showNotification: true,
        // Stays false. This app already speaks, and the wake ladder owns
        // escalation. A notification chime on top of the ladder would be a
        // second, quieter alarm competing with the one designed to wake people.
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(5000),
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: false,
      ),
    );
  }

  void dispose() {
    FlutterForegroundTask.removeTaskDataCallback(_onReceiveTaskData);
    _mediaAckChannel.setMethodCallHandler(null);
    unawaited(_events.close());
  }

  void _onReceiveTaskData(Object data) {
    for (final event in parseServiceData(data)) {
      _emit(event);
    }
  }

  // ---------------------------------------------------------------------
  // Events in: native media buttons and call state
  // ---------------------------------------------------------------------

  Future<dynamic> _onMediaAck(MethodCall call) async {
    if (call.method == 'ack') {
      // iOS forwards which remote command fired (the double-tap maps to
      // different ones across earbuds); Android sends none. It travels WITH
      // the ack so the service writes it to the ride log: the 21 Jul bench
      // proved the on-screen list alone is not evidence, because a rider
      // watching the road never sees it.
      final via = call.arguments is String ? call.arguments as String : '';
      FlutterForegroundTask.sendDataToTask('$wakeAckMediaPrefix$via');
      _emit(const MediaButtonPressed());
      _emit(
        ServiceLogged(
          'Media button received${via.isEmpty ? '' : ' via $via'}, '
          'ack forwarded to service.',
        ),
      );
    }
    if (call.method == 'callState') {
      // iOS only, from CXCallObserver. The audio session cannot see a call
      // that arrives while we are silent (23 Jul bench: a real answered call
      // logged nothing at all), so this is the only signal decision 8 has on
      // iPhone outside our own announcements.
      final inCall = call.arguments == true;
      FlutterForegroundTask.sendDataToTask('$wakeCallStatePrefix$inCall');
      _emit(
        ServiceLogged(
          'Native call state: ${inCall ? 'on a call' : 'call ended'}, '
          'forwarded to service.',
        ),
      );
    }
    return null;
  }

  // ---------------------------------------------------------------------
  // Commands out
  // ---------------------------------------------------------------------

  /// Claims (or releases) media-button routing natively. Held only while a
  /// ladder is live: outside that window the rider's earphone taps must keep
  /// controlling their music, not us.
  Future<void> setMediaSession(bool active) async {
    try {
      final note = await _mediaAckChannel.invokeMethod<String>(
        active ? 'startSession' : 'stopSession',
      );
      _forwardAudioNote(note);
    } catch (error) {
      _emit(
        ServiceLogged(
          'Media session ${active ? 'start' : 'stop'} failed: $error',
        ),
      );
    }
  }

  /// How loud the wake alarm will actually be, 0.0 to 1.0, or null when the
  /// platform will not say.
  ///
  /// FAILS OPEN, like every other pre-flight probe: null shows the rider
  /// nothing rather than a warning we cannot stand behind. A false alarm before
  /// every ride teaches them to tap past Screen 3 on the ride where it mattered.
  ///
  /// THE TWO PLATFORMS MEASURE DIFFERENT THINGS, deliberately. Android reads
  /// STREAM_ALARM, because the tone is played with alarm usage and the rider's
  /// media slider cannot touch it. iOS has no alarm stream, so it reads
  /// outputVolume, which IS what the ladder gets there. Flattening them into
  /// one abstract "volume" would mean reporting a number that is wrong on one
  /// of the two platforms.
  ///
  /// Lives here rather than on [AudioOutputGateway] because it needs the native
  /// channel, and this is the one file allowed to hold it.
  Future<double?> alarmVolume() async {
    try {
      final value = await _mediaAckChannel
          .invokeMethod<double>('getAlarmVolume')
          .timeout(const Duration(seconds: 2));
      if (value == null || value.isNaN || value < 0) return null;
      return value.clamp(0.0, 1.0);
    } catch (_) {
      return null;
    }
  }

  /// The MEDIA slider, 0.0 to 1.0, or null where the platform will not say.
  ///
  /// NEVER A CLAIM ABOUT THE ALARM, and the difference from [alarmVolume] is
  /// the whole reason both exist. The ladder tone rides the alarm stream and
  /// this number cannot touch it, so it must never gate a claim about whether
  /// the alarm can be heard.
  ///
  /// IT IS NO LONGER ONLY A DIAGNOSTIC, corrected 8 Sep 2026. This comment
  /// said "A DIAGNOSTIC, NEVER A WARNING" and was written when the number only
  /// reached the ride log. Since `b599525` it also gates a preflight warning
  /// and can stop a ride from starting, so the sentence was describing the
  /// caller it used to have rather than the contract it offers. Left uncorrected
  /// it is the F1 drift shape exactly: the doc a reader trusts first,
  /// disagreeing with the shipped behaviour. What did NOT change is the clause
  /// above it, which is the part that was ever load-bearing.
  ///
  /// What it explains is everything the app SAYS. Station announcements and the
  /// spoken wake lines are speech, and speech rides the media stream. On 5 Sep
  /// 2026 a tester heard no announcements and no spoken wake while his log
  /// recorded "Alarm volume at start: 100%", and nothing in six logs across
  /// three phones could tell a muted media slider from a broken app.
  ///
  /// ANDROID ONLY TODAY. iOS has no per-stream read behind this channel and
  /// guessing one would be worse than the silence it replaces, so it answers
  /// null there and the log says "unavailable" rather than inventing a number.
  Future<double?> mediaVolume() async {
    try {
      final value = await _mediaAckChannel
          .invokeMethod<double>('getMediaVolume')
          .timeout(const Duration(seconds: 2));
      if (value == null || value.isNaN || value < 0) return null;
      return value.clamp(0.0, 1.0);
    } catch (_) {
      return null;
    }
  }

  /// One short system vibration, iOS only.
  ///
  /// NO LONGER A BENCH. It was written as one, and ADR 0003 then measured an
  /// iPhone buzzing 7 of 7 times from a locked pocket. Since 6 Sep 2026 this is
  /// a load-bearing path: when a call suspends the wake ladder the alarm moves
  /// to vibration, and on iOS this method is how it reaches the hardware. It is
  /// the alarm's ONLY channel for the length of that call.
  ///
  /// Rides the same service-to-main-to-native hop the ladder tone uses, because
  /// the service isolate cannot reach a channel registered on the main engine
  /// (learned the hard way earlier today with the volume probe).
  Future<void> sendNativeVibrate() async {
    try {
      await _mediaAckChannel.invokeMethod<void>('vibrate');
    } catch (error) {
      _emit(ServiceLogged('Native vibrate failed: $error'));
    }
  }

  /// The Android alarm-stream floor while a ladder is live. Above the iPhone's
  /// 0.7 because Android's alarm stream carries only the alarm, so raising it
  /// disturbs nothing else the rider is listening to. On a 7-step slider (the
  /// 3T) this is step 6 of 7.
  static const androidAlarmFloor = 0.8;

  /// Raises the iPhone's media volume to [floor] for the duration of an alarm,
  /// and returns the rider's own volume so it can be put back.
  ///
  /// OWNER DECISION, 13 Aug 2026. iOS has no alarm stream, so the ladder plays
  /// at whatever the media slider says, and his slider is habitually at zero:
  /// the Bench B Part 2 log opened "Alarm volume at start: 0%" and the entire
  /// ladder ran its course in silence. An alarm that obeys a zero slider cannot
  /// do the one job this product exists for.
  ///
  /// Returns null when nothing was changed, which is also what a rider already
  /// above the floor gets, and [restoreAlarmVolume] then leaves them alone.
  /// ONE READ, AND IT IS THE NATIVE ONE. This used to take its own reading
  /// here and remember that, while the native side took a second reading to
  /// decide what to do. `AVAudioSession.outputVolume` is only trustworthy on an
  /// ACTIVE session, and this read lands before the ladder seizes one, so the
  /// two disagreed. On the 14 Aug 2026 bench they disagreed in both directions
  /// within one evening, and the ladder put the rider's phone back to a volume
  /// nobody had measured: 85 percent down to 65, having never raised it.
  ///
  /// Now the answer comes from the side that acts. `raisedFrom` is absent
  /// unless the slider really moved, and absent means null, which
  /// [restoreAlarmVolume] and its caller both read as "leave them alone".
  ///
  /// ANDROID TOO, since 13 Oct 2026 (owner decision). There it raises the
  /// ALARM stream the tone rides, to [androidAlarmFloor], and MainActivity
  /// answers in the same shape. Same rule both ways: absent means untouched.
  Future<double?> raiseAlarmVolume({double floor = 0.7}) async {
    if (!Platform.isIOS && !Platform.isAndroid) return null;
    try {
      final answer = await _mediaAckChannel
          .invokeMapMethod<String, Object?>(
            'raiseAlarmVolume',
            Platform.isAndroid ? androidAlarmFloor : floor,
          )
          .timeout(const Duration(seconds: 2));
      _forwardAudioNote(answer?['note'] as String?);
      // volumeTakenFrom, not an inline cast. This line cannot be reached by a
      // test on a desktop host (see the Platform gate above), so the decision
      // lives where it can be.
      return volumeTakenFrom(answer);
    } catch (error) {
      _emit(ServiceLogged('Could not raise the alarm volume: $error'));
      return null;
    }
  }

  /// Puts the rider's volume back after an alarm. A null [previous] means the
  /// ladder never raised it, and their slider is not ours to move.
  Future<void> restoreAlarmVolume(double? previous) async {
    if ((!Platform.isIOS && !Platform.isAndroid) || previous == null) return;
    try {
      final note = await _mediaAckChannel
          .invokeMethod<String>('restoreAlarmVolume', previous)
          .timeout(const Duration(seconds: 2));
      _forwardAudioNote(note);
    } catch (error) {
      _emit(ServiceLogged('Could not restore the alarm volume: $error'));
    }
  }

  /// Drives the native ladder tone, and carries back what the audio session
  /// did about it.
  Future<void> sendNativeTone(String command, double volume) async {
    try {
      final note = await _mediaAckChannel.invokeMethod<String>(command, volume);
      _forwardAudioNote(note);
    } catch (error) {
      _emit(ServiceLogged('Native tone $command failed: $error'));
    }
  }

  /// Puts an iOS audio-session note into the RIDE LOG, by handing it to the
  /// service isolate that owns the file.
  ///
  /// The debug screen alone is not enough and the 21 Jul benches proved it: a
  /// rider with the phone in a pocket sees nothing, so anything that matters
  /// has to reach the file. Native returns null when there was nothing worth
  /// recording, which is most ticks.
  void _forwardAudioNote(String? note) {
    if (note == null || note.isEmpty) return;
    FlutterForegroundTask.sendDataToTask('$wakeAudioNotePrefix$note');
    _emit(ServiceLogged('Audio session: $note'));
  }

  void ackWakeFromButton() =>
      FlutterForegroundTask.sendDataToTask(wakeAckButtonId);
  void windDownEndNow() =>
      FlutterForegroundTask.sendDataToTask(windDownEndNowId);
  void windDownExtend() =>
      FlutterForegroundTask.sendDataToTask(windDownExtendId);
  void testTts() => FlutterForegroundTask.sendDataToTask('test_tts');
  void testWakeAlert() =>
      FlutterForegroundTask.sendDataToTask('test_wake_alert');
  void testWindDown() => FlutterForegroundTask.sendDataToTask('test_wind_down');

  /// The rider changed the pulse interval while a ride is running.
  ///
  /// DUAL WRITE, deliberately. The message updates the engine that is running
  /// right now; the store is what a restarted service reads. Sending only the
  /// message would lose the change on a restart, and writing only the store
  /// would leave the running ride on the old cadence until it ended.
  Future<void> setPulseInterval({required int? seconds, bool? vibrate}) async {
    await FlutterForegroundTask.saveData(
      key: pulseIntervalKey,
      value: seconds ?? 0,
    );
    if (vibrate != null) {
      await FlutterForegroundTask.saveData(
        key: pulseVibrateKey,
        value: vibrate,
      );
    }
    FlutterForegroundTask.sendDataToTask(
      '$pulseSetPrefix${seconds == null || seconds <= 0 ? 'off' : seconds}',
    );
  }

  /// The rider's wake toggle on Screen 4, for THIS ride only.
  ///
  /// Sent, never saved. Every other setting on that screen writes to the store
  /// as well as sending, so a restarted service picks it up mid-ride; this one
  /// must not, because it resets to armed at every Start and a stored "off"
  /// would outlive the journey it was meant for.
  void setWakeEnabled(bool enabled) =>
      FlutterForegroundTask.sendDataToTask('$wakeEnabledPrefix$enabled');

  /// Pocket Pulse bench, section 7 of docs/design/pocket-pulse.md.
  void testPulse() => FlutterForegroundTask.sendDataToTask('test_pulse');
  void testPulseCollision({int afterMs = 150}) =>
      FlutterForegroundTask.sendDataToTask('$pulseCollidePrefix$afterMs');

  // ---------------------------------------------------------------------
  // Lifecycle and the shared store
  // ---------------------------------------------------------------------

  /// Whether a RIDE is running. A practice ride uses the same service, and it
  /// must never be read as one.
  Future<bool> isRunning() async =>
      await FlutterForegroundTask.isRunningService && !await _practising();

  Future<bool> _practising() async =>
      await FlutterForegroundTask.getData<bool>(key: practiceRunningKey) ??
      false;

  /// Starts the service of the locked-phone test. False when the phone refuses
  /// it, which on Android is what a missing location permission does.
  Future<bool> startPractice() async {
    if (await FlutterForegroundTask.isRunningService) {
      // A ride is a ride. Only an old practice may be replaced.
      if (!await _practising()) return false;
      await FlutterForegroundTask.stopService();
    }
    await FlutterForegroundTask.saveData(key: practiceRunningKey, value: true);
    try {
      final result = await FlutterForegroundTask.startService(
        serviceId: 1,
        notificationTitle: 'Practice ride',
        notificationText: 'Lock your phone and listen for a station.',
        notificationIcon: const NotificationIcon(
          metaDataName: 'com.ballshank.commute_guardian.TRAVEL_MODE_ICON',
        ),
        callback: practiceTaskStartCallback,
      );
      if (result is ServiceRequestSuccess) return true;
    } catch (_) {
      // Refused. Same answer as a failure result.
    }
    await FlutterForegroundTask.saveData(key: practiceRunningKey, value: false);
    return false;
  }

  /// The phone was locked: the station is spoken [PracticeTaskHandler.wait]
  /// from now, unless [holdPractice] comes first.
  void goPractice() => FlutterForegroundTask.sendDataToTask(practiceGo);
  void holdPractice() => FlutterForegroundTask.sendDataToTask(practiceHold);

  /// Ends the practice service, and never a ride.
  Future<void> stopPractice() async {
    if (!await _practising()) return;
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
    await FlutterForegroundTask.saveData(key: practiceRunningKey, value: false);
  }

  /// Everything the store knows about the running ride. Safe to call when no
  /// ride is running: the ids come back null.
  Future<PersistedRide> readPersistedRide() async => PersistedRide(
    originId: await FlutterForegroundTask.getData<String>(key: originIdKey),
    destinationId: await FlutterForegroundTask.getData<String>(
      key: destinationIdKey,
    ),
    routeChainIds: routeChainFromStore(
      await FlutterForegroundTask.getData<String>(key: routeChainKey),
    ),
    destinationReached:
        await FlutterForegroundTask.getData<bool>(key: destinationReachedKey) ??
        false,
    reachedIndex:
        await FlutterForegroundTask.getData<int>(key: reachedIndexKey) ?? -1,
    atStation:
        await FlutterForegroundTask.getData<bool>(key: atStationKey) ?? false,
    startedAt: _dateFromMillis(
      await FlutterForegroundTask.getData<int>(key: rideStartedAtKey),
    ),
    startBatteryPct: _batteryFromStore(
      await FlutterForegroundTask.getData<int>(key: rideStartBatteryKey),
    ),
    rideInFlight:
        await FlutterForegroundTask.getData<bool>(key: rideInFlightKey) ??
        false,
    wakeLadderLive:
        await FlutterForegroundTask.getData<bool>(key: wakeLadderLiveKey) ??
        false,
    wakeRung: await FlutterForegroundTask.getData<int>(key: wakeRungKey) ?? 0,
    wakeClimbing:
        await FlutterForegroundTask.getData<bool>(key: wakeClimbingKey) ?? true,
    wakeStationId: await FlutterForegroundTask.getData<String>(
      key: wakeStationKey,
    ),
    windDownLive:
        await FlutterForegroundTask.getData<bool>(key: windDownLiveKey) ??
        false,
    windDownEndsAt: _dateFromMillis(
      await FlutterForegroundTask.getData<int>(key: windDownEndsAtKey),
    ),
    windDownWindow: Duration(
      seconds:
          await FlutterForegroundTask.getData<int>(key: windDownWindowKey) ??
          WindDown.countdown.inSeconds,
    ),
    alightStationId: _stationFromStore(
      await FlutterForegroundTask.getData<String>(key: alightStationKey),
    ),
    wrongWayStationId: _stationFromStore(
      await FlutterForegroundTask.getData<String>(key: wrongWayStationKey),
    ),
    wrongWayAt: _dateFromMillis(
      await FlutterForegroundTask.getData<int>(key: wrongWayAtKey),
    ),
    alarmsRung: await _countFromStore(alarmsRangKey),
    alarmsAnswered: await _countFromStore(alarmsAnsweredKey),
    wokenAtId: _stationFromStore(
      await FlutterForegroundTask.getData<String>(key: wokenAtKey),
    ),
  );

  static Future<int> _countFromStore(String key) async =>
      routeChainFromStore(
        await FlutterForegroundTask.getData<String>(key: key),
      )?.length ??
      0;

  static DateTime? _dateFromMillis(int? millis) => millis == null || millis <= 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(millis);

  /// -1 is the store's way of saying the platform would not give a reading.
  static int? _batteryFromStore(int? pct) =>
      pct == null || pct < 0 ? null : pct;

  /// Empty is the store's way of saying "no opinion", since saveData has no
  /// null. Null here means the destination, which is where a ride that goes to
  /// plan ends.
  static String? _stationFromStore(String? id) =>
      id == null || id.isEmpty ? null : id;

  /// The rider says this is their train. Kept in the store, so a screen the
  /// phone rebuilds does not ask again.
  Future<void> dismissWrongWay() =>
      FlutterForegroundTask.saveData(key: wrongWayStationKey, value: '');

  /// Clears the history row's seed once the row is written, so a later read
  /// cannot resurrect a journey that has already been recorded.
  Future<void> clearRideRecordSeed() async {
    await FlutterForegroundTask.saveData(key: rideStartedAtKey, value: 0);
    await FlutterForegroundTask.saveData(key: rideStartBatteryKey, value: -1);
  }

  /// Forgets the interrupted ride, so the offer to resume it is made ONCE.
  ///
  /// Forgets the interrupted ride. Two callers, both of them an ending the
  /// rider chose: [stopRide] and the decline on Screen 1.
  ///
  /// A rider who says no must not be asked the same question at every launch
  /// until the three-hour window runs out.
  ///
  /// A RESUME MUST NOT CALL THIS. The new service writes the flag true again as
  /// it starts, so clearing it from here would be a race against the ride we
  /// just began, and the loser is a ride nobody offers back the second time.
  Future<void> clearRideInFlight() => writeRideInFlight(false);

  Future<void> requestBatteryOptimizationExemption() async {
    if (Platform.isAndroid &&
        !await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    }
  }

  /// Hands the ride over through the shared store, then starts the service.
  ///
  /// The journey crosses as IDS, never as an object: the service isolate has
  /// its own heap and its own planner, and replans from these two ids exactly
  /// as it always has.
  Future<bool> startRide({
    required String originStationId,
    required String destinationStationId,
    required String notificationText,
    required bool sarvamGreeting,
    required bool sarvamClips,
    required DateTime startedAt,
    int? startBatteryPct,
    // Pocket Pulse's settings, handed over HERE and not only on change. The
    // first build shipped the mid-ride push alone, and the interval never
    // reached a ride that simply started with the pulse already switched on:
    // the store key was written only when a ride was already running.
    int? pulseIntervalSeconds,
    bool pulseVibrate = true,
    // Read at START like the pulse settings, and for the same reason: a
    // setting that only crosses on change never reaches a ride that simply
    // began with it already set. Defaults to OFF so a caller that forgets it
    // sends nothing rather than sending without consent.
    bool shareAnonymousUsage = false,
    bool announceEveryStation = true,
    // Same rule again: read at START, not only on change. Unlike the pulse
    // interval this one has no mid-ride push at all, on purpose. Every engine
    // renders its sentences from the language it was constructed with and the
    // clip pack is opened from one directory, so a ride keeps the voice it
    // began in and a rider who switches language hears it on the next ride.
    AppLanguage language = AppLanguage.english,
    // Whether Screen 3's commit window has already spoken the route. See
    // [routeSpokenKey]. Defaults FALSE so a caller that forgets it gets the
    // full welcome, which says too much rather than too little.
    bool routeAlreadySpoken = false,
    // The chain the rider CHOSE, or null for the ordinary route. See
    // [routeChainKey]: two ids do not name a route, so without this a resume
    // comes back down the other corridor.
    List<String>? routeChainIds,
  }) async {
    // The service can hold one job. A ride never waits behind a practice.
    await stopPractice();
    await FlutterForegroundTask.saveData(
      key: originIdKey,
      value: originStationId,
    );
    // WRITTEN EVERY START, including as an empty string, because a stale chain
    // from the PREVIOUS ride is worse than none: it would select a corridor
    // for a journey it was never planned for. Same rule the progress keys
    // learned on 18 Aug 2026.
    await FlutterForegroundTask.saveData(
      key: routeChainKey,
      value: routeChainToStore(routeChainIds),
    );
    await FlutterForegroundTask.saveData(
      key: destinationIdKey,
      value: destinationStationId,
    );
    // Armed false here, set true by the service when the destination arrival
    // actually speaks. Gates the turnaround default in _defaultOriginToRideEnd.
    await FlutterForegroundTask.saveData(
      key: destinationReachedKey,
      value: false,
    );
    // CLEARED FOR THE SAME REASON, and it never was until 18 Aug 2026. Progress
    // is written by the service and read back by a UI the OS recreated, so it
    // outlived the ride that wrote it: a new journey read the PREVIOUS one's
    // index until its own first station passed, and Screen 4 drew a rider
    // partway down a chain they had not started. -1 and false are what the
    // reader already treats as "no progress yet", so this only makes the store
    // say at Start what every reader already assumes.
    //
    // A RESUME CLEARS IT TOO, on purpose. `resumeInterrupted` documents that
    // nothing seeds the progress of a resumed ride, because RideProgress
    // localizes on its first fix and announces nothing; until now that claim
    // was only true by accident of this key being stale. It is true by
    // construction now.
    await FlutterForegroundTask.saveData(key: reachedIndexKey, value: -1);
    await FlutterForegroundTask.saveData(key: atStationKey, value: false);
    // And the last ride's alarms are not this one's.
    // Nor is where it ended. A ride the phone killed never cleared it, and the
    // next one would open telling the rider they had passed their stop.
    for (final key in [
      alarmsRangKey,
      alarmsAnsweredKey,
      wokenAtKey,
      alightStationKey,
      wrongWayStationKey,
    ]) {
      await FlutterForegroundTask.saveData(key: key, value: '');
    }
    // The history row's seed, stored beside the ride rather than held in a
    // widget, so a journey survives the app being swiped out of recents with
    // its record intact. -1 means "the platform would not say".
    await FlutterForegroundTask.saveData(
      key: rideStartedAtKey,
      value: startedAt.millisecondsSinceEpoch,
    );
    await FlutterForegroundTask.saveData(
      key: rideStartBatteryKey,
      value: startBatteryPct ?? -1,
    );
    await FlutterForegroundTask.saveData(
      key: sarvamGreetingKey,
      value: sarvamGreeting,
    );
    await FlutterForegroundTask.saveData(
      key: sarvamClipsKey,
      value: sarvamClips,
    );
    await FlutterForegroundTask.saveData(
      key: pulseIntervalKey,
      value: pulseIntervalSeconds ?? 0,
    );
    await FlutterForegroundTask.saveData(
      key: pulseVibrateKey,
      value: pulseVibrate,
    );
    await FlutterForegroundTask.saveData(
      key: shareUsageKey,
      value: shareAnonymousUsage,
    );
    await FlutterForegroundTask.saveData(key: languageKey, value: language.tag);
    await FlutterForegroundTask.saveData(
      key: routeSpokenKey,
      value: routeAlreadySpoken,
    );
    await FlutterForegroundTask.saveData(
      key: announceEveryStationServiceKey,
      value: announceEveryStation,
    );
    // Measured HERE and not in the service, which cannot reach the channel that
    // answers. -1 means the platform would not say, because the store holds
    // primitives and a null would be indistinguishable from an absent key on a
    // service the OS recreated mid-ride.
    await FlutterForegroundTask.saveData(
      key: alarmVolumeKey,
      value: await alarmVolume() ?? -1.0,
    );
    // THE TWO NUMBERS THAT ANSWER "I HEARD NOTHING", measured here for the same
    // reason the alarm volume is: the channel and the audio session both answer
    // on the main engine, and the service has its own.
    //
    // -1 and the route string carry "the platform would not say" explicitly,
    // because the store holds primitives and a null is indistinguishable from a
    // key an OS-recreated service never received.
    await FlutterForegroundTask.saveData(
      key: mediaVolumeKey,
      value: await mediaVolume() ?? -1.0,
    );
    // OrUnknown, not the fail-open probe: an unreadable route must reach the log
    // as "unknown", never as "earphones". The key is simply not written when
    // nobody knows, and the service already reads a missing key as unknown.
    final earphones = await const AudioOutputGateway()
        .earphonesConnectedOrUnknown();
    if (earphones != null) {
      await FlutterForegroundTask.saveData(
        key: earphonesAtStartKey,
        value: earphones,
      );
    }

    final result = await FlutterForegroundTask.startService(
      serviceId: 1,
      notificationTitle: 'Travel Mode active',
      notificationText: notificationText,
      // NAMED, BECAUSE THE FALLBACK IS WRONG AND LOOKS BROKEN. With no icon
      // the plugin uses `appInfo.icon`, and Android renders a small icon from
      // its ALPHA CHANNEL ONLY, tinted to one colour. `ic_launcher` is
      // 96 percent opaque, so the lock screen and the shade drew a SOLID WHITE
      // SQUARE where the logo should be. Reported from the 3T, 10 Sep 2026:
      // "I can't see the logo on the locked screen and on the notifications".
      //
      // THE MARK IS A BELL, NOT THE BADGE, and `tool/build_app_icons.py`
      // already explains why in its own words: reduced to one colour that
      // artwork "is a grey blob". At 24 dp the train is mush and the sound
      // arcs close up. The bell survives, and it is the element that means
      // what this notification means.
      //
      // SET ONCE, HERE, AND NOT ON EVERY UPDATE. The station line is rewritten
      // at every crossing through `updateService`, and the plugin's
      // `NotificationContent.updateData` writes each field with `?.let`, so an
      // update that omits the icon LEAVES THE STORED ONE ALONE. Read off the
      // Kotlin rather than assumed, because clearing by omission is the exact
      // shape of bug this project keeps finding.
      //
      // The string is the MANIFEST META-DATA NAME, not the drawable name. See
      // android/app/src/main/AndroidManifest.xml and
      // tool/build_notification_icon.py, which draws the thing.
      notificationIcon: const NotificationIcon(
        metaDataName: 'com.ballshank.commute_guardian.TRAVEL_MODE_ICON',
      ),
      callback: geofenceTaskStartCallback,
    );
    return result is ServiceRequestSuccess;
  }

  /// The rider pressed End journey.
  ///
  /// CLEARS THE IN-FLIGHT FLAG, and this is now the only place a rider-chosen
  /// end does. The service's onDestroy used to, and the 17 Aug 2026 bench
  /// proved it cannot be trusted with the job: iOS runs onDestroy on a
  /// swipe-away too, and kills the process partway through it. Here the ride is
  /// unambiguously over because somebody said so, and this isolate is not the
  /// one being torn down.
  ///
  /// Cleared BEFORE the service is asked to stop, so the write cannot lose a
  /// race with its teardown.
  Future<void> stopRide() async {
    await clearRideInFlight();
    await FlutterForegroundTask.stopService();
  }
}
