import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../models/app_settings.dart';
import '../services/analytics.dart';
import '../services/crash_reporting.dart';
import '../services/geofence_chain_service.dart';
import '../services/relaunch_lifeline.dart';
import '../services/reported_speed.dart';
import '../services/arrival_estimate.dart';
import '../services/ride_card.dart';
import '../services/ride_notification.dart';
import '../services/ride_numbers.dart';

/// Entry point the foreground service isolate calls to install the handler.
/// Must stay top-level (or static) per flutter_foreground_task's contract.
@pragma('vm:entry-point')
void geofenceTaskStartCallback() {
  FlutterForegroundTask.setTaskHandler(GeofenceTaskHandler());
}

/// Keys the picked ride is passed under. The service runs in its OWN isolate with
/// its own heap, so it cannot read the picker's state directly; these are written
/// by the UI before the service starts and read back here. See
/// [FlutterForegroundTask.saveData].
const originIdKey = 'origin_station_id';
const destinationIdKey = 'destination_station_id';

/// The chain the rider's CHOSEN route runs along, station ids in order, joined
/// with commas.
///
/// C7c, second half. Two ids do not name a route: Ghansoli to CSMT goes via
/// Vashi or via Thane, and the planner picks one on a two-station tiebreak.
/// So a ride that stored only its endpoints came back down the OTHER corridor
/// after an OS kill, and the wake ladder then watched a chain the rider was
/// not on.
///
/// A KEY, NOT A PAYLOAD. A Journey carries interchanges, platforms and walk
/// crossings that no list of ids can rebuild, so this is handed to
/// `JourneyPlanner.planAlong`, which returns the alternative it matches. A
/// chain that no longer plans falls back to the ordinary route rather than
/// costing the rider the ride.
///
/// ABSENT IS THE ORDINARY RIDE, and always will be for a rider who never opens
/// a picker.
const routeChainKey = 'route_chain_ids';

/// The chain as the store holds it, and back again.
///
/// ONE CODEC, BESIDE ITS OWN KEY, and it was written three times before this.
/// The UI joined it, the UI's reader split it, and the service isolate split
/// it again by hand. The two splitters had already disagreed: on ',,' one
/// answered null and the other an empty list. Nothing rode on that yet, which
/// is luck rather than design.
///
/// A STRING BECAUSE THE STORE HOLDS NO LISTS. `FlutterForegroundTask` keeps
/// String, int, bool and double and nothing else.
///
/// ABSENT, EMPTY AND SEPARATORS-ONLY ARE ALL ONE ANSWER: no chosen route,
/// which is the ordinary ride. [routeChainToStore] writes the empty string for
/// null rather than skipping the key, because leaving it alone would hand this
/// ride the PREVIOUS ride's corridor.
String routeChainToStore(List<String>? ids) =>
    ids == null || ids.isEmpty ? '' : ids.join(',');

List<String>? routeChainFromStore(String? stored) {
  if (stored == null || stored.isEmpty) return null;
  final ids = stored.split(',').where((id) => id.isNotEmpty).toList();
  return ids.isEmpty ? null : ids;
}

/// Debug bench flag: play the bundled Sarvam greeting clip at Start (Android
/// only). Written by the debug screen's toggle, read once at service start.
const sarvamGreetingKey = 'sarvam_greeting';

/// Debug bench flag, clip slice 2: station announcements play as full-phrase
/// Sarvam clips from the pushed pack (Android only), device TTS otherwise.
const sarvamClipsKey = 'sarvam_clips';

/// Whether the CURRENT ride announced arrival at its destination. Written false
/// by the UI at Start, true by the service on arrival, read back by the UI at
/// Stop to decide if the turnaround origin default can be trusted.
const destinationReachedKey = 'destination_reached';

/// How far along the chain the ride has provably got. Saved as well as sent,
/// so a UI the OS recreated mid-ride draws Screen 4 correctly with no user
/// action, the way the destination already survives that.
const reachedIndexKey = 'reached_index';

/// Whether the train is standing IN the station at [reachedIndexKey] rather
/// than somewhere past it. Travels beside the index because it changes while
/// the index does not: see `GeofenceChainService.onProgress`.
const atStationKey = 'at_station';

/// The alarms of this ride, for the history row: the stations it rang for, the
/// ones the rider answered, both comma-joined ids, and where the train was at
/// the last answer.
///
/// IDS AND NOT COUNTS, so an alarm that a call or a restart brings back is
/// still one alarm.
const alarmsRangKey = 'alarms_rang';
const alarmsAnsweredKey = 'alarms_answered';
const wokenAtKey = 'woken_at_station';

/// When the ride started, epoch millis, and the battery it started on.
///
/// THE HISTORY ROW'S SEED. These used to be widget fields, so swiping the app
/// out of recents (which does NOT stop the ride: the service restarts itself a
/// second later) completed a journey that then never appeared in History. The
/// ride survived and its record did not. They live beside the ride now, for the
/// same reason the destination does.
const rideStartedAtKey = 'ride_started_at';
const rideStartBatteryKey = 'ride_start_battery';

/// Whether a ride is in flight, written by the SERVICE and by nobody else.
///
/// THE KILL DISCRIMINATOR. `isRunningService` answers about right now, and a
/// process iOS jetsammed answers the same "no" as a journey the rider finished
/// on purpose. This flag separates them: it goes true as the service starts and
/// false in [GeofenceTaskHandler.onDestroy], which runs on End, on the OS
/// reclaiming the service and on a timeout, and did NOT run on the 16 Aug kill.
/// True with no service running therefore means the ride was interrupted.
///
/// Written HERE rather than in the UI's startRide for the same reason the
/// farewell is spoken here: only this isolate knows the ride really began, and
/// only this isolate is present for both ends of it. See
/// lib/services/ride_resume.dart for what the flag is allowed to buy.
const rideInFlightKey = 'ride_in_flight';

/// Writes [rideInFlightKey] AND moves the iOS relaunch lifeline with it.
///
/// ONE FUNCTION SO THE TWO CANNOT DRIFT. The lifeline's whole job is to bring
/// back a ride that this flag says should still be running, so the flag is
/// exactly its lifetime: armed while a ride is in flight, disarmed the moment
/// an ending is chosen. Kept together by construction rather than by three
/// call sites remembering, because the failure of forgetting is invisible on
/// this desk (a lifeline left armed wakes a phone for a ride that is over, and
/// a lifeline never armed does nothing at all, and neither shows up in a test
/// run or on Android).
///
/// Called from BOTH isolates, which is why it is a top-level function next to
/// the key rather than a method on either side. See
/// lib/services/relaunch_lifeline.dart.
Future<void> writeRideInFlight(bool inFlight) async {
  await FlutterForegroundTask.saveData(key: rideInFlightKey, value: inFlight);
  await const RelaunchLifeline().setArmed(inFlight);
}

/// Whether Screen 3's commit window already spoke the route out loud.
///
/// Crosses at START like every other ride setting, and for the same reason: a
/// value that only travels on change never reaches a ride that simply began
/// with it set. It shortens the spoken welcome to drop the two station names
/// the window has just said. See `SpokenCopy.welcomeBody`.
///
/// FALSE ON EVERY PATH WITHOUT A WINDOW, which is a resume from Screen 1 and
/// the unattended relaunch. There the welcome is the ONLY route confirmation
/// the rider gets, and shortening it would take it away from the one case that
/// cannot ask for it back.
const routeSpokenKey = 'route_spoken_at_start';

/// Wind-down action ids, shared by the notification buttons and the debug
/// screen's sendDataToTask messages.
const windDownEndNowId = 'wind_down_end_now';
const windDownExtendId = 'wind_down_extend';

/// Wake acknowledgment messages. The two carry the SOURCE because the ride log
/// is the only capture a sideloaded iPhone gives us, and a stand-down looks
/// identical from an earphone tap and from the on-screen button. The 21 Jul
/// bench could not tell them apart, which is what this exists to end: the
/// earphone form carries the remote command that fired, so a real tap leaves
/// proof in the file even with the phone in a pocket.
const wakeAckButtonId = 'wake_ack';
const wakeAckMediaPrefix = 'wake_ack_media:';

/// Bench only: fire a Pocket Pulse chime N ms into a spoken line, reproducing
/// the 21 Jul collision that once stood the wake ladder down. See
/// docs/design/pocket-pulse.md section 7, item 2.
const pulseCollidePrefix = 'test_pulse_collide:';

/// Pocket Pulse's settings, handed to the service at ride start the same way
/// the Sarvam flags are. They live in the STORE rather than in a message
/// because settings are written in the UI isolate's drift database, which the
/// service isolate never opens, and because a restarted service has to be able
/// to read them back.
const pulseIntervalKey = 'pulse_interval_s';
const pulseVibrateKey = 'pulse_vibrate';

/// What Travel Mode speaks in, as the `AppLanguage` tag (`hi-IN`), crossing
/// the isolate the same way and for the same reasons.
///
/// Absent means English, which is the language every string in the app is
/// written in and the only one the bundled greeting clip exists for. A
/// restarted service reads it back, so a ride that was announcing in Marathi
/// before the swipe carries on in Marathi after it.
const languageKey = 'announcement_language';

/// `AppSettings.announceEveryStation`, read once at Start like the language.
///
/// WIRED 12 AUG 2026, AND IT NEVER HAD BEEN. The switch was written to settings
/// and read back into AppSettings and consumed by nothing: the raw key appeared
/// in exactly one file. Its row promised "Off announces only your stop, and
/// still wakes you" while every station was announced anyway, which is worse
/// than the wake toggle deleted on 11 Aug, because that one changed nothing
/// SILENTLY and this one said a sentence.
const announceEveryStationServiceKey = 'announce_every_station_ride';

/// How loud the wake alarm will be, 0.0 to 1.0, measured by the UI at Start.
///
/// CROSSES THROUGH THE STORE BECAUSE IT HAS TO. The number comes from a native
/// method channel registered on the MAIN Flutter engine, and this isolate runs
/// its own engine, so the service cannot ask for it: the call would return null
/// on every real ride while passing every desk test.
///
/// It is a LOG LINE, not a decision. Nothing in the ride reads it. It exists
/// because on 11 Aug 2026 a wake ladder went live, seized the audio session
/// exclusively, climbed all three rungs, and the owner heard nothing, and no
/// log anywhere recorded the one number that decides whether success is
/// audible. Absent means the platform would not say.
///
/// CORRECTED 14 Aug 2026, LATE. An earlier version of this comment said this
/// number was the untrustworthy one. That was backwards, and it was written
/// before the evening's benches finished.
///
/// THIS READING HAS BEEN RIGHT EVERY TIME. `alarmVolume()` activates the
/// session as `.ambient` with `mixWithOthers` before reading, and it reported
/// 90 percent when the rider's slider was at 90. The LADDER's reading is the
/// wrong one: `seizeSession()` takes `.playback` with no options, which is
/// EXCLUSIVE, and then reads 65 percent for the same slider, four samples
/// running.
///
/// So the variable is the CATEGORY, not the timing, and taking an exclusive
/// session appears to change which route's volume iOS reports. That is a
/// HYPOTHESIS awaiting one bench, not a fact. Until it is measured, prefer
/// this number over the ladder's.
const alarmVolumeKey = 'alarm_volume_at_start';

/// The media slider at ride start, and whether audio was going to earphones.
///
/// THE INSTRUMENT THE 5 SEP 2026 RIDE DID NOT HAVE. A tester heard no station
/// announcements and no spoken wake, on a phone whose log said the alarm volume
/// was 100 percent. Speech rides the media stream and the tone rides the alarm
/// stream, so those are different questions, and the log could only answer one
/// of them. Nothing in six logs across three phones could separate a muted
/// slider, a phone playing to its own speaker in a 90 km/h carriage, and a real
/// fault in the app.
///
/// Diagnostics only. Neither gates anything, and neither may: the preflight
/// already owns the decision to warn a rider, and a second opinion arriving
/// mid-ride would be a warning nobody can act on with the phone in a pocket.
const mediaVolumeKey = 'media_volume_at_start';
const earphonesAtStartKey = 'earphones_at_start';

/// The rider's analytics opt-out, `AppSettings.shareAnonymousUsage`.
///
/// Crosses the isolate boundary through the STORE for the same reason the
/// pulse interval does: settings live in drift and the service isolate never
/// opens that database. Written at every Start, so a rider who switches it off
/// between rides is honoured on the next one, and read by a RESTARTED service
/// too, which is what keeps a swiped-away ride from quietly re-enabling it.
///
/// Absent means OFF. A missing key must never read as consent.
const shareUsageKey = 'share_anonymous_usage';

/// The rider changed the Pocket Pulse interval MID-RIDE. Carries seconds, or
/// the literal `off`.
const pulseSetPrefix = 'pulse_set:';

/// The rider's wake toggle, per ride. `wake_enabled:true` or `:false`.
///
/// A COMMAND AND NOT A STORE KEY, deliberately, unlike the pulse settings. Those
/// are settings that must survive a service restart mid-ride; this one must NOT.
/// It resets to armed at every Start by design, and a stored value is exactly
/// how "off" would outlive the journey the rider switched it off for.
const wakeEnabledPrefix = 'wake_enabled:';

/// A pulse interval change from the UI.
///
/// A COMMAND with a null interval means "the rider turned it off". A null
/// COMMAND means "that message was not about the pulse". Collapsing the two
/// would let a garbled message silence the pulse for the rest of a ride, which
/// is why [parsePulseCommand] refuses to guess.
class PulseCommand {
  const PulseCommand(this.intervalS);

  /// Seconds between chimes, or null for off.
  final int? intervalS;
}

/// Reads a [pulseSetPrefix] message, or null if [data] is not one.
///
/// Pure, and separated from the handler's switch for the same reason
/// [parseServiceData] is separated from the client: this is a string crossing
/// an isolate boundary with a plugin either side, so a mistake here is
/// invisible to every other test and surfaces only on a device, mid-ride.
PulseCommand? parsePulseCommand(Object data) {
  if (data is! String || !data.startsWith(pulseSetPrefix)) return null;
  final payload = data.substring(pulseSetPrefix.length);
  if (payload == 'off') return const PulseCommand(null);
  final seconds = int.tryParse(payload);
  // Unparseable: ignore it. Reading a garbled payload as "off" would silence
  // the pulse for the rest of the ride on a single corrupt message.
  return seconds == null ? null : PulseCommand(seconds);
}

/// Whether an alert is asking to be answered right now. Saved as well as sent,
/// for the reason the 30 Jul swipe bench made concrete: these were transient,
/// so a UI the OS recreated (or that the rider swiped away and reopened) came
/// back believing nothing was live. With the alarm sounding, that left NO way
/// to acknowledge it, because liveness is edge-triggered and the next rung
/// does not re-announce it. The store is what a rebuilt UI reads.
const wakeLadderLiveKey = 'wake_ladder_live';
const windDownLiveKey = 'wind_down_live';

/// The live ladder's rung and whether it is still climbing. The alert screen's
/// glow steps with the sound, so a UI born mid-alarm has to know how loud the
/// alarm already is rather than restart its visual at rung one.
const wakeRungKey = 'wake_rung';

/// The station a live ladder is ringing for.
const wakeStationKey = 'wake_station';
const wakeClimbingKey = 'wake_climbing';

/// The live countdown's deadline (epoch millis, 0 for none) and the window it
/// was set from (seconds). Screen 5 needs both to draw a ring that means
/// anything; without them a UI born mid-countdown would invent a fresh minute.
const windDownEndsAtKey = 'wind_down_ends_at_ms';
const windDownWindowKey = 'wind_down_window_s';

/// The station the rider will actually get off at, which after an overshoot is
/// not the one they picked. Empty means "the destination", because saveData has
/// no null. Screen 5 names this station, so a rider carried past Shahad and
/// told to alight at Ambivli is not congratulated on arriving at Shahad.
const alightStationKey = 'alight_station_id';

/// The station one stop the wrong way that the rider reached, and when (ms).
/// Empty when they are on their route, or said this is their train.
const wrongWayStationKey = 'wrong_way_station_id';
const wrongWayAtKey = 'wrong_way_at_ms';

/// Native call state from iOS CallKit, forwarded main isolate -> service.
/// Android has no counterpart and does not need one: there the audio session
/// already reports a real call, because the ringtone interrupts us.
const wakeCallStatePrefix = 'wake_call_state:';

/// What the iOS audio session did when the alarm asked for it, forwarded main
/// isolate -> service so it lands in the ride log rather than in NSLog, where
/// a sideloaded build cannot read it.
const wakeAudioNotePrefix = 'wake_audio:';

/// Runs the ride inside the Android foreground service isolate so it survives
/// screen lock and app backgrounding.
class GeofenceTaskHandler extends TaskHandler {
  GeofenceChainService? _chain;

  /// Which alerts are asking to be answered. Held here, not read back from the
  /// store, because the notification's buttons are composed from BOTH and one
  /// callback must not wipe the other's buttons off the notification.
  bool _wakeLadderLive = false;
  bool _windDownLive = false;

  /// The ongoing Travel Mode notification's actions, recomputed whenever either
  /// alert changes.
  ///
  /// This is the ack a pocketed, locked phone can actually reach. Until the
  /// 30 Jul bench the wake ladder attached nothing here, so an alarm on a
  /// phone whose app had been swiped out of recents could not be answered at
  /// all: the media session dies with the UI, and the on-screen button dies
  /// with it. The rider's only remaining option was ending the whole journey.
  ///
  /// Android shows at most three actions, which is exactly the worst case here.
  List<NotificationButton> get _buttons => [
    if (_wakeLadderLive)
      const NotificationButton(id: wakeAckButtonId, text: "I'm awake"),
    if (_windDownLive) ...const [
      NotificationButton(id: windDownEndNowId, text: 'End now'),
      NotificationButton(id: windDownExtendId, text: 'Extend 10 min'),
    ],
  ];

  void _updateNotificationButtons() => _updateNotification(buttons: true);

  /// Rewrites the ongoing notification's second line as the ride moves.
  ///
  /// The plugin owns this notification on both platforms. On top of it,
  /// [RideCard] draws the ride as a line: the progress notification of
  /// Android 16 and the lock screen card of an iPhone.
  ///
  /// THE BUTTONS ARE NOT TOUCHED HERE, and that is not an oversight. This app
  /// learned on 30 Jul 2026 that the notification's actions are the only ack a
  /// swiped-out, pocketed phone has, so a station crossing that wiped a live
  /// "I'm awake" would be a silent, ride-only regression of the worst kind.
  ///
  /// READ OFF THE PLUGIN, NOT ASSUMED. `NotificationContent.updateData` in
  /// flutter_foreground_task 9.2.2 writes each field with `?.let`, so a field
  /// this call does not pass is left exactly as it was. Text-only updates keep
  /// the buttons, and [_updateNotificationButtons] keeps the text, so the two
  /// callers are independent by the plugin's own construction rather than by
  /// our timing.
  void _updateNotificationText() => _updateNotification();

  void _updateNotification({bool buttons = false}) {
    final chain = _chain;
    if (chain == null) return;
    final stations = chain.chain;
    final bells = chain.wakeEnabled
        ? wakeStations(stations, chain.changeStationIds, _reachedIndex)
        : const <int>{};
    final words = _wakeLadderLive
        ? wakeNotification(stations, _wakeStationId, chain.language)
        : rideNotification(
            chain: stations,
            reachedIndex: _reachedIndex,
            atStation: _atStation,
            language: chain.language,
            arrival: _timing.arrival,
            nextMinutes: _timing.nextMinutes,
            held: _timing.held,
            wakesAt: bells.firstOrNull,
            changes: chain.changeStationIds,
            carriedTo: chain.carriedTo,
          );
    if (words.text.isEmpty && !buttons) return;
    final card = RideCard.of(
      words: words,
      chain: stations,
      language: chain.language,
      reachedIndex: _reachedIndex,
      atStation: _atStation,
      timing: _timing,
      times: _times,
      legs: chain.legs,
      bells: bells,
      waking: _wakeLadderLive,
      buttons: _buttons.length,
      carriedTo: chain.carriedTo,
    );
    if (!buttons && mapEquals(card, _shownCard)) return;
    final changedWords = words != _shownWords;
    _shownCard = card;
    _shownWords = words;
    final shownButtons = _buttons;
    // ONE AT A TIME. Two that overlap could leave the older words on the
    // phone, or take a live "I'm awake" off it.
    _notifying = _notifying
        .then((_) async {
          final drawn = buttons ? CardDrawn.no : await RideCard.show(card);
          if (drawn == CardDrawn.yes) return;
          if (drawn == CardDrawn.gone) {
            // The rider swiped it away. It comes back with the alarm, whose
            // buttons are a reason, and not with every minute.
            return;
          }
          if (changedWords || buttons) {
            await FlutterForegroundTask.updateService(
              notificationTitle: words.text.isEmpty ? null : words.title,
              notificationText: words.text.isEmpty ? null : words.text,
              notificationButtons: buttons ? shownButtons : null,
            );
          }
          if (buttons) await RideCard.show(card);
        })
        .catchError((Object _) {});
  }

  Future<void> _notifying = Future.value();
  Map<String, Object?>? _shownCard;

  int _reachedIndex = -1;
  bool _atStation = false;
  String? _wakeStationId;
  ({String title, String text})? _shownWords;

  /// Adds [id] to the stored set under [key]. One at a time, because each reads
  /// what the last one wrote.
  Future<void> _noteAlarm(String key, String id) => _alarmWrites = _alarmWrites
      .then((_) async {
        final ids = {
          ...?routeChainFromStore(
            await FlutterForegroundTask.getData<String>(key: key),
          ),
        };
        if (!ids.add(id)) return;
        await FlutterForegroundTask.saveData(key: key, value: ids.join(','));
      })
      .catchError((Object _) {});

  Future<void> _alarmWrites = Future.value();

  Map<String, double>? _legMinutes;
  ArrivalEstimate? _estimate;
  RideTiming _timing = noTiming;
  Timer? _arrivalStale;

  /// Works the arrival estimate out from this fix and shows it if it changed.
  /// Reads the ride and never touches it.
  void _estimateArrival(double lat, double lng, double accuracyM) {
    final chain = _chain;
    final legMinutes = _legMinutes;
    if (chain == null || legMinutes == null || chain.chain.isEmpty) return;
    // One wild fix takes nothing off the screen. Ninety seconds without a good
    // one does, below.
    if (accuracyM > ArrivalEstimate.maxAccuracyM) return;
    final estimate = _estimate ??= ArrivalEstimate(
      chain: chain.chain,
      legMinutes: legMinutes,
      changes: chain.changeStationIds,
    );
    _showArrival(
      estimate.onFix(
        lat: lat,
        lng: lng,
        accuracyM: accuracyM,
        at: DateTime.now(),
        reachedIndex: _reachedIndex,
        atStation: _atStation,
      ),
    );
    _showTimes(estimate.times);
    // With no fixes the train's place is not known, so the number goes too.
    _arrivalStale?.cancel();
    _arrivalStale = Timer(const Duration(seconds: 90), () {
      _showArrival(noTiming);
      _showTimes(
        RideTimes(
          passedIndex: _times.passedIndex,
          passedAt: _times.passedAt,
          kmLeft: _times.kmLeft,
        ),
      );
    });
  }

  RideTimes _times = RideTimes.none;

  void _showTimes(RideTimes times) {
    if (times == _times) return;
    _times = times;
    int millis(DateTime? at) => at?.millisecondsSinceEpoch ?? 0;
    FlutterForegroundTask.sendDataToMain({
      'stationTimes': [for (final at in times.expected) millis(at)],
      'passedIndex': times.passedIndex ?? -1,
      'passedAt': millis(times.passedAt),
      'kmLeft': times.kmLeft,
    });
    _updateNotificationText();
  }

  void _showArrival(RideTiming timing) {
    if (timing == _timing) return;
    _timing = timing;
    final range = timing.arrival;
    FlutterForegroundTask.sendDataToMain({
      'arrival': [
        if (range != null) ...[range.from, range.to],
      ],
      'nextMinutes': timing.nextMinutes,
      'held': timing.held,
    });
    _updateNotificationText();
  }

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // This isolate has no screen, so a crash in it is SILENT: the ride simply
    // stops watching and the rider finds out by missing their stop. It is
    // therefore the half of the app most worth reporting, and the half a
    // report is least likely to arrive from by any other route.
    //
    // BOUNDED, not open ended. Starting an SDK here happens on the ride's
    // critical path, and this app starts rides in cuttings and tunnels. Two
    // seconds buys the coverage of an error thrown while planning the journey;
    // beyond that the ride matters more than the report of it. Does nothing
    // without a DSN.
    await CrashReporting.initServiceIsolate()
        .timeout(const Duration(seconds: 2))
        .catchError((Object _) {});

    final originId = await FlutterForegroundTask.getData<String>(
      key: originIdKey,
    );
    final destinationId = await FlutterForegroundTask.getData<String>(
      key: destinationIdKey,
    );
    if (originId == null || destinationId == null) {
      return;
    }
    // Set AFTER the ids are proved present, so a service started with an empty
    // store cannot leave a flag behind that outlives it and offers to resume a
    // ride that never had a route. See [rideInFlightKey].
    await writeRideInFlight(true);
    // A service the phone restarted has forgotten that it said this, so nothing
    // would ever take it back.
    await FlutterForegroundTask.saveData(key: wrongWayStationKey, value: '');
    final sarvamGreeting =
        await FlutterForegroundTask.getData<bool>(key: sarvamGreetingKey) ??
        false;
    final sarvamClips =
        await FlutterForegroundTask.getData<bool>(key: sarvamClipsKey) ?? false;

    // Absent reads as OFF, deliberately: a missing key is not consent.
    final shareUsage =
        await FlutterForegroundTask.getData<bool>(key: shareUsageKey) ?? false;
    // NOT AWAITED AT ALL. Aptabase's init POSTS to the network before it
    // completes and the package sets no timeout, so awaiting it here put a
    // hung socket between the rider and Travel Mode starting. Counting a ride
    // must never delay one. Events queued meanwhile still go out: Analytics
    // waits for readiness on the send side, where nothing is blocked.
    unawaited(
      Analytics.init(enabled: shareUsage, isolate: AnalyticsIsolate.service),
    );

    // Not awaited: a ride never waits for a number it does not depend on.
    unawaited(
      ArrivalEstimate.loadLegMinutes()
          .then((minutes) => _legMinutes = minutes)
          .catchError((Object _) => const <String, double>{}),
    );

    _chain = GeofenceChainService(
      onLog: _sendLog,
      sarvamGreeting: sarvamGreeting,
      sarvamClips: sarvamClips,
      // The ride events fire from HERE rather than from the UI, because the
      // 30 Jul swipe bench proved the UI can die mid-ride while the service
      // rides on. Reporting from the UI would silently drop exactly the rides
      // that matter most: a pocketed phone with the app swiped away.
      analytics: Analytics(enabled: shareUsage),
      onDestinationReached: () {
        // Sent AND saved, like progress. The save alone was enough while the
        // only reader was the history row at teardown; Screen 5 has to open the
        // moment the rider is standing on the platform, and nothing was
        // announcing that.
        FlutterForegroundTask.sendDataToMain({'destinationReached': true});
        FlutterForegroundTask.saveData(key: destinationReachedKey, value: true);
      },
      onProgress: (reachedIndex, atStation) {
        // Sent AND saved: the stream is the low-latency path, the store is what
        // a recreated process reads. Screen 4 must be right when the OS kills
        // the UI mid-ride and rebuilds it, with no user action.
        FlutterForegroundTask.sendDataToMain({
          'reachedIndex': reachedIndex,
          'atStation': atStation,
        });
        FlutterForegroundTask.saveData(
          key: reachedIndexKey,
          value: reachedIndex,
        );
        FlutterForegroundTask.saveData(key: atStationKey, value: atStation);
        if (reachedIndex != _reachedIndex) {
          // The screen drops its minutes at a new station, so the next estimate
          // must cross even when it happens to be the same number.
          _timing = (
            arrival: _timing.arrival,
            nextMinutes: null,
            held: _timing.held,
          );
        }
        _reachedIndex = reachedIndex;
        _atStation = atStation;
        _updateNotificationText();
      },
      onAlarmRang: (stationId) =>
          unawaited(_noteAlarm(alarmsRangKey, stationId)),
      onAlarmAnswered: (stationId, atStationId) {
        unawaited(_noteAlarm(alarmsAnsweredKey, stationId));
        FlutterForegroundTask.saveData(
          key: wokenAtKey,
          value: atStationId ?? '',
        );
      },
      onWakeLadderLive: (live, rung, climbing, stationId) {
        _wakeLadderLive = live;
        _wakeStationId = stationId;
        FlutterForegroundTask.sendDataToMain({
          'wakeLadderLive': live,
          'wakeRung': rung,
          'wakeClimbing': climbing,
          'wakeStationId': stationId,
        });
        // Saved BEFORE liveness, so a UI that reads the store never sees a live
        // ladder beside the last ladder's station.
        if (stationId != null) {
          FlutterForegroundTask.saveData(key: wakeStationKey, value: stationId);
        }
        FlutterForegroundTask.saveData(key: wakeLadderLiveKey, value: live);
        // Saved as well as sent, for the same reason liveness is: a UI born
        // mid-alarm (the 30 Jul swipe case) has to show the right glow, not
        // restart the ladder's visual at rung one.
        FlutterForegroundTask.saveData(key: wakeRungKey, value: rung);
        FlutterForegroundTask.saveData(key: wakeClimbingKey, value: climbing);
        _updateNotificationButtons();
        _updateNotificationText();
      },
      onIosVibrate: () =>
          FlutterForegroundTask.sendDataToMain({'vibrate': true}),
      onIosToneCommand: (command, volume) {
        FlutterForegroundTask.sendDataToMain({
          'toneCommand': command,
          'toneVolume': volume,
        });
      },
      onRawFix: (location) {
        FlutterForegroundTask.sendDataToMain({
          'fixLat': location.latitude,
          'fixLng': location.longitude,
          'fixAccuracyM': location.accuracy,
          // Sent raw, sentinel and all. Both platforms use a negative number to
          // mean "no reading", and parseServiceData turns that into null once,
          // at the boundary, so nothing downstream carries the knowledge. It
          // was already on every fix the service saw and was simply dropped
          // here until 18 Aug 2026.
          'fixSpeedMs': reportedSpeedMs(
            speed: location.speed,
            speedAccuracy: location.speedAccuracy,
            isAndroid: Platform.isAndroid,
          ),
        });
        _estimateArrival(
          location.latitude,
          location.longitude,
          location.accuracy,
        );
      },
      onWindDownLive: (live, endsAt, window) {
        _windDownLive = live;
        // Sent AND saved, for the same reason progress is: the stream is the
        // low-latency path, the store is what a UI born mid-countdown reads.
        // Screen 5 draws real seconds, so a stale deadline is a lie about how
        // long the rider has to get off.
        FlutterForegroundTask.sendDataToMain({
          'windDownLive': live,
          'windDownEndsAtMs': endsAt?.millisecondsSinceEpoch,
          'windDownWindowS': window.inSeconds,
        });
        FlutterForegroundTask.saveData(key: windDownLiveKey, value: live);
        FlutterForegroundTask.saveData(
          key: windDownEndsAtKey,
          value: endsAt?.millisecondsSinceEpoch ?? 0,
        );
        FlutterForegroundTask.saveData(
          key: windDownWindowKey,
          value: window.inSeconds,
        );
        _updateNotificationButtons();
      },
      // Sent AND saved, like everything else the ride learns mid-flight. This
      // one moves at most once per ride, at an overshoot pin, and Screen 5 may
      // well be opened by a process that was recreated in between.
      onAlightingAt: (stationId) {
        FlutterForegroundTask.sendDataToMain({'alightStationId': stationId});
        FlutterForegroundTask.saveData(key: alightStationKey, value: stationId);
        _updateNotificationText();
      },
      onWrongWay: (stationId) {
        final at = DateTime.now().millisecondsSinceEpoch;
        FlutterForegroundTask.sendDataToMain({
          'wrongWayStationId': stationId ?? '',
          'wrongWayAtMs': at,
        });
        FlutterForegroundTask.saveData(key: wrongWayAtKey, value: at);
        FlutterForegroundTask.saveData(
          key: wrongWayStationKey,
          value: stationId ?? '',
        );
      },
      onAutoOff: () => _autoOff(),
    );
    // The ride's own start time, from the store, so the four-hour backstop
    // survives an OS recreation. Reading the clock inside the chain would give
    // a forgotten ride a fresh four hours every time the service restarted,
    // and a restart is not hypothetical: the 30 Jul swipe bench proved the
    // service comes back about a second after the app is swiped away.
    final startedAtMs = await FlutterForegroundTask.getData<int>(
      key: rideStartedAtKey,
    );

    // THE CORRIDOR THE RIDER CHOSE, read here beside the ids it belongs with.
    // Split rather than stored as a list because the store holds no lists.
    // Missing or empty is the ordinary route, which is what every ride before
    // C7c has and what a rider who never opens a picker will always have.
    final routeChainIds = routeChainFromStore(
      await FlutterForegroundTask.getData<String>(key: routeChainKey),
    );

    // NO SILENT HALF-RIDE. A start that threw before the location stream was
    // open left "Travel Mode active" on the phone with nothing watching the
    // line. Ending it out loud is the honest answer; one that threw later is
    // reported and rides on.
    try {
      await _chain!.start(
        originId: originId,
        destinationId: destinationId,
        routeChainIds: routeChainIds,
        rideStartedAt: startedAtMs == null || startedAtMs <= 0
            ? null
            : DateTime.fromMillisecondsSinceEpoch(startedAtMs),
        pulseIntervalS:
            await FlutterForegroundTask.getData<int>(key: pulseIntervalKey) ??
            0,
        pulseVibrate:
            await FlutterForegroundTask.getData<bool>(key: pulseVibrateKey) ??
            true,
        // fromTag falls back to English for a missing key and for a tag this
        // build does not know, so a store written by an older or newer version
        // can only ever cost the rider their language choice, never the ride.
        language: AppLanguage.fromTag(
          await FlutterForegroundTask.getData<String>(key: languageKey),
        ),
        // Defaults TRUE for a missing key, which is the safe side: an older store,
        // or a service the OS recreated mid-ride, costs the rider extra
        // announcements and never their stop.
        announceEveryStation:
            await FlutterForegroundTask.getData<bool>(
              key: announceEveryStationServiceKey,
            ) ??
            true,
        alarmVolume: await FlutterForegroundTask.getData<double>(
          key: alarmVolumeKey,
        ),
        mediaVolume: await FlutterForegroundTask.getData<double>(
          key: mediaVolumeKey,
        ),
        // NULL, not false, for a missing key. False would assert the rider was on
        // their speaker, which is a claim, and an older store has no opinion.
        earphonesAtStart: await FlutterForegroundTask.getData<bool>(
          key: earphonesAtStartKey,
        ),
        // Defaults FALSE for a missing key, which is the safe side here too: an
        // older store costs the rider a repeated pair of station names, never a
        // route confirmation they never got. See [routeSpokenKey].
        routeAlreadySpoken:
            await FlutterForegroundTask.getData<bool>(key: routeSpokenKey) ??
            false,
      );
    } catch (error, stackTrace) {
      CrashReporting.report(error, stackTrace);
      if (!(_chain?.isWatching ?? true)) await _autoOff();
    }
  }

  /// The wind-down countdown expired or [End now] was pressed: run the
  /// normal ride teardown (farewell included), tell a live UI to flip back
  /// to idle, then stop the whole foreground service. The chain is nulled
  /// first so onDestroy cannot run stop() a second time and speak a second
  /// farewell.
  Future<void> _autoOff() async {
    final chain = _chain;
    if (chain == null) return;
    _chain = null;
    FlutterForegroundTask.sendDataToMain({'rideEnded': true});
    // AN ENDING THE APP CHOSE, so the ride is finished and must not be offered
    // back. Written BEFORE the farewell, unlike the line this replaced, because
    // anything sitting behind a 2.5 s spoken farewell is a line that may never
    // run. This path covers the wind-down auto-off and the four-hour timeout,
    // which ends down the same route. See [rideInFlightKey].
    await writeRideInFlight(false);
    try {
      await chain.stop(reason: 'wind-down auto-off');
    } catch (error, stackTrace) {
      CrashReporting.report(error, stackTrace);
    } finally {
      // Whatever the teardown did, the notification must not outlive the ride.
      await FlutterForegroundTask.stopService();
    }
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    _chain?.onTick(timestamp);
  }

  @override
  void onNotificationButtonPressed(String id) {
    switch (id) {
      case wakeAckButtonId:
        // Named apart from the screen button so the ride log says which
        // surface answered, the way the earphone tap already does.
        _chain?.wakeAck(source: 'notification button');
      case windDownEndNowId:
        _chain?.windDownEndNow();
      case windDownExtendId:
        _chain?.windDownExtend();
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _arrivalStale?.cancel();
    unawaited(RideCard.end());
    // onDestroy covers the rider holding End, the OS reclaiming the
    // service, and a timeout. Only the first is the rider's doing, but
    // the handler cannot tell them apart, so the line stays honest about
    // that rather than guessing.
    try {
      await _chain?.stop(reason: 'service destroyed (End pressed, or the OS)');
    } catch (error, stackTrace) {
      // The flags below must still be cleared, or the next ride opens on them.
      CrashReporting.report(error, stackTrace);
    }
    _chain = null;
    // [rideInFlightKey] IS DELIBERATELY NOT CLEARED HERE, and the 17 Aug 2026
    // bench is why. It used to be, on the reasoning that onDestroy means "an
    // ending we were present for". The logs killed that reasoning twice over.
    //
    // iOS DOES call this on a swipe-away, through applicationWillTerminate,
    // and a swipe is not the rider ending a ride: on iOS it kills Travel Mode
    // silently, with no notification, which is exactly the case worth offering
    // back. And it DID NOT FINISH: both killed rides logged "Journey ending"
    // and then stopped dead, because the process died inside the 2.5 s
    // farewell that this line used to sit behind. The offer appeared because
    // the write was unreachable, which is luck, not a design. A shorter
    // farewell would have silently turned the feature off.
    //
    // The flag is cleared where an ending is actually CHOSEN instead: in
    // [_autoOff] for the wind-down and the four-hour timeout, and in
    // RideServiceClient.stopRide for the rider pressing End journey.
    // The clip flags are per-Start choices, but saveData persists across
    // app restarts. Cleared here so a service start that bypasses the UI
    // (OS recreation, reboot restart) cannot replay a stale opt-in.
    await FlutterForegroundTask.saveData(key: sarvamGreetingKey, value: false);
    await FlutterForegroundTask.saveData(key: sarvamClipsKey, value: false);
    // Same reasoning, and it matters more: a stale true here would have the
    // next ride's UI open claiming an alarm that is not sounding, and claim
    // the rider's media buttons for it.
    _wakeLadderLive = false;
    _windDownLive = false;
    await FlutterForegroundTask.saveData(key: wakeLadderLiveKey, value: false);
    await FlutterForegroundTask.saveData(key: windDownLiveKey, value: false);
    // And the same again: a stale pin from a ride that overshot would name the
    // wrong platform on the NEXT ride's arrival screen.
    await FlutterForegroundTask.saveData(key: alightStationKey, value: '');
  }

  @override
  void onReceiveData(Object data) {
    switch (data) {
      // THE RIDER'S WAKE TOGGLE, AND IT NEVER ARRIVED UNTIL 16 SEP 2026.
      //
      // This case was written in `onNotificationButtonPressed`, which only
      // ever receives NOTIFICATION BUTTON IDS. `RideServiceClient
      // .setWakeEnabled` sends through `sendDataToTask`, and that is delivered
      // here. So the message was pattern-matched in a handler it could never
      // reach, and the toggle on Screen 4 did nothing at all: the rider could
      // switch their alarm to "Wake-up off" and the ladder stayed armed.
      //
      // The ride log is what proved it. Three benches on 16 Sep, the toggle
      // pressed in each, and not one `WAKE armed` or `WAKE DISARMED` line.
      // `setWakeEnabled` logs on every real change, so its silence was the
      // evidence.
      case final String message when message.startsWith(wakeEnabledPrefix):
        _chain?.setWakeEnabled(
          message.substring(wakeEnabledPrefix.length) == 'true',
        );
        // The lock screen names the station the alarm starts at.
        _updateNotificationText();
      case 'test_tts':
        _chain?.testAnnounce();
      case 'test_wake_alert':
        _chain?.testWakeAlert();
      case 'test_wind_down':
        _chain?.testWindDown();
      case 'test_pulse':
        _chain?.testPulse();
      case final String message when parsePulseCommand(message) != null:
        _chain?.setPulseInterval(parsePulseCommand(message)!.intervalS);
      case final String message when message.startsWith(pulseCollidePrefix):
        _chain?.testPulse(
          collideAfterMs:
              int.tryParse(message.substring(pulseCollidePrefix.length)) ?? 150,
        );
      case wakeAckButtonId:
        _chain?.wakeAck(source: 'screen button');
      case final String message when message.startsWith(wakeAckMediaPrefix):
        final via = message.substring(wakeAckMediaPrefix.length);
        _chain?.wakeAck(
          source: via.isEmpty ? 'media button' : 'media button ($via)',
        );
      case final String message when message.startsWith(wakeCallStatePrefix):
        _chain?.onNativeCallState(
          message.substring(wakeCallStatePrefix.length) == 'true',
        );
      case final String message when message.startsWith(wakeAudioNotePrefix):
        _chain?.onNativeAudioNote(
          message.substring(wakeAudioNotePrefix.length),
        );
      case windDownEndNowId:
        _chain?.windDownEndNow();
      case windDownExtendId:
        _chain?.windDownExtend();
    }
  }

  void _sendLog(String message) {
    FlutterForegroundTask.sendDataToMain({
      'timestampMillis': DateTime.now().millisecondsSinceEpoch,
      'message': message,
    });
  }
}
