import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/app_database.dart';
import '../services/arrival_estimate.dart';
import '../services/ride_resume.dart';
import '../services/relaunch_lifeline.dart';
import '../services/ride_service_client.dart';
import '../services/wind_down.dart';

/// The running-ride half of the state model.
///
/// Where journey_providers.dart holds things that RECOMPUTE (see the
/// Journey/Ride distinction in CONTEXT.md), everything here describes a ride
/// that only the service isolate can know about. It cannot be derived, only
/// reported, so it is either read back from the shared store or received as an
/// event. See docs/design/riverpod-adoption.md.

/// The one door to the service isolate, owned by exactly one provider.
///
/// Created and started here rather than by a widget, so the subscription
/// outlives any screen and an activity recreation does not tear the bridge
/// down and put it back up.
final rideServiceClientProvider = Provider<RideServiceClient>((ref) {
  final client = RideServiceClient()..start();
  ref.onDispose(client.dispose);
  return client;
});

// ---------------------------------------------------------------------------
// The ride itself: store-backed, therefore recreation-proof
// ---------------------------------------------------------------------------

/// A ride the service is running right now.
///
/// THE INVARIANT: every field here is recoverable from the shared store alone.
/// That is what makes activity recreation a non-event rather than the blank
/// route of 15 Jul. Nothing may be added to this class that the store cannot
/// answer for after the process dies; transient signals belong in
/// [RideAlerts].
class LiveRide {
  const LiveRide({
    required this.originId,
    required this.destinationId,
    required this.destinationReached,
    this.reachedIndex = -1,
    this.atStation = false,
    this.alightStationId,
    this.routeChainIds,
    this.wrongWay,
    this.startedAt,
  });

  final String originId;
  final String destinationId;

  /// The corridor the SERVICE is riding, from the store it was started with.
  ///
  /// Carried so the UI can plan the same ride rather than replanning from the
  /// two ids and drawing the other corridor. See [JourneyDraft.routeChainIds].
  final List<String>? routeChainIds;

  /// The station the rider will actually get off at, or null for the
  /// destination they picked.
  ///
  /// It differs only when the rider was carried past their stop and the app
  /// told them to alight at an overshoot pin. Screen 5 names this, so it is the
  /// difference between "You've arrived at Shahad" and the truth, which is that
  /// they are standing at Ambivli.
  final String? alightStationId;

  /// True only once the destination arrival announcement actually spoke.
  final bool destinationReached;

  /// How far along the chain the ride has provably got, or -1 before the first
  /// station. Comes from the service's own RideProgress, never re-derived here.
  final int reachedIndex;

  /// Standing IN the station at [reachedIndex] rather than past it on the way
  /// to the next. The engine has always known this; until the 9 Aug ride it
  /// had no way to say so, and Screen 4 drew a train sitting at a platform as
  /// though it had already left.
  final bool atStation;

  /// One stop the wrong way, and when they got there. Null on their route.
  final ({String stationId, DateTime? at})? wrongWay;

  final DateTime? startedAt;

  LiveRide _with({
    bool? destinationReached,
    int? reachedIndex,
    bool? atStation,
    String? alightStationId,
    ({({String stationId, DateTime? at})? to})? wrongWay,
  }) => LiveRide(
    originId: originId,
    destinationId: destinationId,
    destinationReached: destinationReached ?? this.destinationReached,
    reachedIndex: reachedIndex ?? this.reachedIndex,
    atStation: atStation ?? this.atStation,
    alightStationId: alightStationId ?? this.alightStationId,
    routeChainIds: routeChainIds,
    wrongWay: wrongWay == null ? this.wrongWay : wrongWay.to,
    startedAt: startedAt,
  );

  /// Any station after the first is proof they are on their route.
  LiveRide withIndex(int index, {required bool atStation}) => _with(
    reachedIndex: index,
    atStation: atStation,
    wrongWay: index > 0 ? (to: null) : null,
  );

  LiveRide withAlightAt(String stationId) => _with(alightStationId: stationId);

  LiveRide withWrongWay(String? stationId, DateTime? at) => _with(
    wrongWay: (to: stationId == null ? null : (stationId: stationId, at: at)),
  );

  LiveRide get arrived => _with(destinationReached: true);
}

/// The running ride, or null when none is running.
///
/// build() reads the store, so a freshly recreated process gets the same
/// answer the dead one had, with no widget involved and no user action.
class LiveRideNotifier extends AsyncNotifier<LiveRide?> {
  @override
  Future<LiveRide?> build() {
    // The store is the seed; the event stream is only the low-latency path.
    // Without this subscription the projection would be correct on arrival and
    // then frozen, and the service ending a ride on its own (wind-down
    // auto-off) would leave the screen claiming a ride that stopped.
    final subscription = ref.watch(rideServiceClientProvider).events.listen((
      event,
    ) {
      if (event is RideEndedByService) unawaited(refresh());
      // Advance in place rather than re-reading the store: the store is the
      // seed and the survivor, the stream is the low-latency path, and a full
      // refresh on every station would make Screen 4 wait on a plugin read to
      // move a dot the service already told us about.
      if (event is RideProgressed) {
        final current = state.valueOrNull;
        if (current != null) {
          state = AsyncData(
            current.withIndex(event.reachedIndex, atStation: event.atStation),
          );
        }
      }
      // Advanced in place for the same reason progress is: Screen 5 opens on
      // this edge, and a store re-read would put a plugin call between the
      // rider standing on the platform and being told they have arrived.
      if (event is DestinationReached) {
        final current = state.valueOrNull;
        if (current != null && !current.destinationReached) {
          state = AsyncData(current.arrived);
        }
      }
      // The overshoot case, and the reason this is an event at all: the pin is
      // reached AFTER the arrival, so Screen 5 may already be open and naming
      // the wrong platform when it lands.
      if (event is AlightingAt) {
        final current = state.valueOrNull;
        if (current != null && current.alightStationId != event.stationId) {
          state = AsyncData(current.withAlightAt(event.stationId));
        }
      }
      if (event is WrongWay) {
        final current = state.valueOrNull;
        if (current != null) {
          state = AsyncData(current.withWrongWay(event.stationId, event.at));
        }
      }
    });
    ref.onDispose(subscription.cancel);
    return _readFromStore();
  }

  Future<LiveRide?> _readFromStore() async {
    final client = ref.read(rideServiceClientProvider);
    try {
      if (!await client.isRunning()) return null;
      final persisted = await client.readPersistedRide();
      final originId = persisted.originId;
      final destinationId = persisted.destinationId;
      // A running service with no ids in the store is a store race, not a
      // ride. Reporting no ride is the safe read: the screen falls back to
      // the normal GPS origin fill, exactly as it did before.
      if (originId == null || destinationId == null) return null;
      return LiveRide(
        originId: originId,
        destinationId: destinationId,
        destinationReached: persisted.destinationReached,
        reachedIndex: persisted.reachedIndex,
        atStation: persisted.atStation,
        alightStationId: persisted.alightStationId,
        routeChainIds: persisted.routeChainIds,
        startedAt: persisted.startedAt,
        wrongWay: switch (persisted.wrongWayStationId) {
          final id? => (stationId: id, at: persisted.wrongWayAt),
          null => null,
        },
      );
    } catch (_) {
      // No service plumbing (widget tests) or a store race.
      return null;
    }
  }

  /// The rider says this is their train. The ride goes on as it was.
  Future<void> dismissWrongWay() async {
    final current = state.valueOrNull;
    if (current != null) state = AsyncData(current.withWrongWay(null, null));
    await ref.read(rideServiceClientProvider).dismissWrongWay();
  }

  /// Re-reads the store. Called after starting or ending a ride, so the UI
  /// never holds an opinion about liveness that the store disagrees with.
  Future<void> refresh() async {
    state = AsyncData(await _readFromStore());
  }
}

/// What the service last worked out about the time left. Its own provider because [LiveRide] may only hold what the
/// store can answer for, and this is allowed to be missing after a restart.
class ArrivalNotifier extends Notifier<RideTiming> {
  int? _reached;

  @override
  RideTiming build() {
    final subscription = ref.watch(rideServiceClientProvider).events.listen((
      event,
    ) {
      if (event is ArrivalEstimated) state = event.timing;
      // The minutes were to the station just reached. The next estimate is a
      // second away, and until then the screen said "Dombivli, 1 min" at
      // Thakurli (seen on the 3T, 31 Dec 2026).
      if (event is RideProgressed) {
        if (_reached != null && event.reachedIndex != _reached) {
          state = (arrival: state.arrival, nextMinutes: null, held: state.held);
        }
        _reached = event.reachedIndex;
      }
      if (event is RideEndedByService) state = noTiming;
    });
    ref.onDispose(subscription.cancel);
    return noTiming;
  }

  /// A new ride starts with nothing known.
  void reset() {
    _reached = null;
    state = noTiming;
  }
}

/// The clock times along the line, from the same estimate.
class RideTimesNotifier extends Notifier<RideTimes> {
  @override
  RideTimes build() {
    final subscription = ref.watch(rideServiceClientProvider).events.listen((
      event,
    ) {
      if (event is StationTimesEstimated) state = event.times;
      if (event is RideEndedByService) state = RideTimes.none;
    });
    ref.onDispose(subscription.cancel);
    return RideTimes.none;
  }

  /// A new ride starts with nothing known.
  void reset() => state = RideTimes.none;
}

final rideTimesProvider = NotifierProvider<RideTimesNotifier, RideTimes>(
  RideTimesNotifier.new,
);

final arrivalProvider = NotifierProvider<ArrivalNotifier, RideTiming>(
  ArrivalNotifier.new,
);

final liveRideProvider = AsyncNotifierProvider<LiveRideNotifier, LiveRide?>(
  LiveRideNotifier.new,
);

/// Whether a ride is running at all. Loading counts as "not running", which is
/// what the screen assumed before this provider existed.
final isRideRunningProvider = Provider<bool>(
  (ref) => ref.watch(liveRideProvider).valueOrNull != null,
);

// ---------------------------------------------------------------------------
// The ride that was killed
// ---------------------------------------------------------------------------

/// A journey the store still believes is in progress, with no service running
/// it. Null in every healthy state, which is nearly always.
///
/// DELIBERATELY NOT PART OF [LiveRide], and this is the load-bearing choice
/// here. [isRideRunningProvider] is read all over the app to mean "Travel Mode
/// is on", and it hangs off liveRideProvider. Folding a dead ride into that
/// would light Screen 4, the ride notification and the alert routing for a
/// journey nothing is watching, which is the exact failure this was built to
/// make visible. An interrupted ride is an OFFER, and until the rider accepts
/// it the app is not on a ride.
class InterruptedRideNotifier extends AsyncNotifier<InterruptedRide?> {
  @override
  Future<InterruptedRide?> build() => _read();

  Future<InterruptedRide?> _read() async {
    try {
      // Read INSIDE the try, unlike the older notifiers above. Building the
      // real client registers a native method-call handler, which throws under
      // a bare test binding, and this provider is read at LAUNCH where an
      // exception is a white screen rather than a missing offer.
      final client = ref.read(rideServiceClientProvider);
      return interruptedRideFrom(
        await client.readPersistedRide(),
        serviceRunning: await client.isRunning(),
        // Read once and handed in, so the whole decision stays pure and
        // testable at the desk. See interruptedRideFrom.
        now: DateTime.now(),
      );
    } catch (_) {
      // No service plumbing (widget tests) or a store race. Offering nothing is
      // the safe answer: the rider keeps the app they had before this existed.
      return null;
    }
  }

  Future<void> refresh() async => state = AsyncData(await _read());

  /// The rider said no, or a resume has taken the ride over. Forgets the ride
  /// so the question is asked once. See [RideServiceClient.clearRideInFlight].
  Future<void> dismiss() async {
    state = const AsyncData(null);
    await ref.read(rideServiceClientProvider).clearRideInFlight();
  }
}

final interruptedRideProvider =
    AsyncNotifierProvider<InterruptedRideNotifier, InterruptedRide?>(
      InterruptedRideNotifier.new,
    );

// ---------------------------------------------------------------------------
// Alerts: deliberately NOT store-backed
// ---------------------------------------------------------------------------

/// What the app is currently asking the rider for.
///
/// STORE-BACKED SINCE 30 JUL, and the bench that changed it is worth keeping.
/// These used to be deliberately transient, on the reasoning that a recreated
/// UI would lose the on-screen "I'm awake" button only "until the next rung's
/// event arrives". THAT REASONING WAS WRONG: liveness is edge-triggered, rungs
/// do not re-announce it, so the button never came back at all. Swiping the
/// app out of recents mid-alarm left a rider with a full-volume alarm and no
/// way to answer it, because the media session dies with the UI too. The
/// service now persists both flags next to the sendDataToMain that announces
/// them, and [build] seeds from the store.
class RideAlerts {
  const RideAlerts({
    this.wakeLadderLive = false,
    this.wakeRung = 0,
    this.wakeClimbing = true,
    this.wakeStationId,
    this.windDownLive = false,
    this.windDownEndsAt,
    this.windDownWindow = WindDown.countdown,
  });

  /// The wake ladder is asking to be acknowledged. Drives the "I'm awake"
  /// button and the native media session.
  final bool wakeLadderLive;

  /// Which rung it is on, and whether it is still climbing. The alert screen's
  /// glow steps with the sound, so these travel with liveness rather than being
  /// guessed: a ladder climbing 1 to 3 never changes [wakeLadderLive].
  final int wakeRung;
  final bool wakeClimbing;

  /// The station the ladder is ringing for. Null when it is not known, and the
  /// destination is then the honest guess.
  final String? wakeStationId;

  /// The post-arrival auto-off countdown is running.
  final bool windDownLive;

  /// When it ends by itself, and the window that deadline was set from.
  /// Screen 5's ring is drawn from these, so they come from the service rather
  /// than being started fresh whenever this screen happens to appear.
  final DateTime? windDownEndsAt;
  final Duration windDownWindow;
}

class RideAlertsNotifier extends Notifier<RideAlerts> {
  @override
  RideAlerts build() {
    final subscription = ref
        .watch(rideServiceClientProvider)
        .events
        .listen(_onEvent);
    ref.onDispose(subscription.cancel);
    // The store read is async and this notifier is not, so the seed lands a
    // frame or two later. That is fine: false then true is a button appearing,
    // where the old behaviour was a button that never appeared.
    unawaited(_seedFromStore());
    return const RideAlerts();
  }

  /// Recovers liveness the UI was never present to hear announced.
  ///
  /// Re-claims the media session when a ladder turns out to be live, because
  /// the earphone tap is the ack a rider with the phone in their pocket
  /// actually uses, and it was released when the previous UI died.
  Future<void> _seedFromStore() async {
    final client = ref.read(rideServiceClientProvider);
    try {
      final persisted = await client.readPersistedRide();
      if (!persisted.wakeLadderLive && !persisted.windDownLive) return;
      // An event may have arrived while the read was in flight; it is fresher
      // than the store, so it wins.
      state = RideAlerts(
        wakeLadderLive: state.wakeLadderLive || persisted.wakeLadderLive,
        wakeRung: state.wakeLadderLive ? state.wakeRung : persisted.wakeRung,
        wakeClimbing: state.wakeLadderLive
            ? state.wakeClimbing
            : persisted.wakeClimbing,
        wakeStationId: state.wakeStationId ?? persisted.wakeStationId,
        windDownLive: state.windDownLive || persisted.windDownLive,
        // The event, if one arrived while the read was in flight, is fresher.
        windDownEndsAt: state.windDownEndsAt ?? persisted.windDownEndsAt,
        windDownWindow: state.windDownEndsAt != null
            ? state.windDownWindow
            : persisted.windDownWindow,
      );
      if (state.wakeLadderLive) await client.setMediaSession(true);
    } catch (_) {
      // No service plumbing (widget tests) or a store race. The event stream
      // is still the primary path.
    }
  }

  /// Re-reads the store after the UI has been AWAY, and takes it as the truth.
  ///
  /// THE 9 AUG RIDE IS WHY THIS EXISTS. Every fact on this side arrives by
  /// `sendDataToMain`, which has no queue: an iOS UI isolate suspended in a
  /// pocket does not receive the event, it loses it. The rider acknowledged the
  /// alarm with an earphone tap at 20:52:54, the service stood the ladder down
  /// and said so, and this notifier never heard it. The alert screen pops on
  /// liveness going false, so it never left; and every press of "I'm awake"
  /// reached a service with no live ladder, which changes nothing, which sends
  /// nothing. Sixty-six presses are in that ride log. He force-stopped the app.
  ///
  /// AUTHORITATIVE, and that is the difference from [_seedFromStore]. That one
  /// ORs the store into the state, which can only ever turn an alarm ON: it was
  /// written for a UI that was newly born and could not hold a stale opinion. A
  /// resumed UI holds exactly that, so ORing would have left the alarm stuck
  /// on. The store is safe to trust here because the service writes it on every
  /// change, false as well as true (see `onWakeLadderLive` in the task
  /// handler), and any event arriving after this read is fresher and wins by
  /// simply landing later.
  Future<void> resync() async {
    final client = ref.read(rideServiceClientProvider);
    try {
      final persisted = await client.readPersistedRide();
      state = RideAlerts(
        wakeLadderLive: persisted.wakeLadderLive,
        wakeRung: persisted.wakeRung,
        wakeClimbing: persisted.wakeClimbing,
        wakeStationId: persisted.wakeStationId,
        windDownLive: persisted.windDownLive,
        windDownEndsAt: persisted.windDownEndsAt,
        windDownWindow: persisted.windDownWindow,
      );
      // Only ever CLAIMED here, never released. A ladder that stood down while
      // we were away released the session on the service side already, and a
      // release from here would be a new way for this screen to take the
      // earphone buttons off the rider's music.
      if (state.wakeLadderLive) await client.setMediaSession(true);
    } catch (_) {
      // No service plumbing (widget tests) or a store race. The event stream
      // is still the primary path.
    }
  }

  void _onEvent(ServiceEvent event) {
    switch (event) {
      case WakeLadderChanged(
        :final live,
        :final rung,
        :final climbing,
        :final stationId,
      ):
        state = RideAlerts(
          wakeLadderLive: live,
          wakeRung: rung,
          wakeClimbing: climbing,
          wakeStationId: stationId ?? (live ? state.wakeStationId : null),
          windDownLive: state.windDownLive,
          windDownEndsAt: state.windDownEndsAt,
          windDownWindow: state.windDownWindow,
        );
        // Claim media buttons exactly while a ladder is live, so the rider's
        // earphone taps keep controlling their music the rest of the time.
        unawaited(ref.read(rideServiceClientProvider).setMediaSession(live));
        // AND TAKE THE VOLUME WITH THEM, on iOS only. Owner decision 13 Aug
        // 2026: the phone has no alarm stream, the ladder plays at whatever
        // the media slider says, and his slider is habitually at zero. Bench B
        // Part 2 opened "Alarm volume at start: 0%" and the whole ladder ran
        // its course in silence.
        //
        // Hung on LIVENESS rather than on the tone, because the check-in
        // speaks 25 seconds before the first tone and is the rung most riders
        // will ever hear. Raised once when the ladder arms, put back when it
        // stands down, and never raised for a rider already loud enough.
        unawaited(_followAlarmVolume(live));
      case WindDownChanged(:final live, :final endsAt, :final window):
        state = RideAlerts(
          wakeLadderLive: state.wakeLadderLive,
          wakeRung: state.wakeRung,
          wakeClimbing: state.wakeClimbing,
          wakeStationId: state.wakeStationId,
          windDownLive: live,
          windDownEndsAt: endsAt,
          windDownWindow: window,
        );
      case VibrateCommanded():
        unawaited(ref.read(rideServiceClientProvider).sendNativeVibrate());
      case ToneCommanded(:final command, :final volume):
        unawaited(
          ref.read(rideServiceClientProvider).sendNativeTone(command, volume),
        );
      case ServiceLogged():
      case RideEndedByService():
      case ServiceFix():
      case ArrivalEstimated():
      case StationTimesEstimated():
      case RideProgressed():
      case DestinationReached():
      case AlightingAt():
      case WrongWay():
      case MediaButtonPressed():
      case PracticeReported():
        // Not alerts. Progress belongs to LiveRide, which owns the projection;
        // duplicating it here would give Screen 4 two places to disagree with
        // itself about where the train is.
        break;
    }
  }

  /// Clears both alerts as a ride tears down.
  ///
  /// The rider's own media volume, remembered only while WE raised it.
  ///
  /// Null means the ladder never touched it, and their slider is not ours to
  /// move: a rider who was already loud enough, or a platform that refused,
  /// all end here and are left exactly alone.
  double? _volumeBeforeLadder;

  /// Raises the media volume while an alarm is live and puts it back after.
  /// See the note at [WakeLadderChanged]. iOS (media) and, since 13 Oct 2026,
  /// Android (the alarm stream); the platform gate lives in the client.
  ///
  /// ONE AT A TIME, IN ORDER. The raise can take two seconds to answer, and a
  /// rider who is awake answers the alarm in one. The restore then found
  /// nothing remembered, the raise landed after it, and the phone was left at
  /// a volume its owner never chose (29 Dec 2026).
  Future<void> _followAlarmVolume(bool live) => _volumeWork = _volumeWork
      .then((_) => _moveAlarmVolume(live))
      .catchError((Object _) {
        // A platform that refused. The ladder sounds at the rider's volume.
      });

  Future<void> _volumeWork = Future<void>.value();

  Future<void> _moveAlarmVolume(bool live) async {
    final client = ref.read(rideServiceClientProvider);
    if (live) {
      // A ladder re-arming after a call must not overwrite the rider's real
      // volume with the one we ourselves set a minute ago.
      _volumeBeforeLadder ??= await client.raiseAlarmVolume();
      return;
    }
    // NOTHING WE DID NOT TAKE. A rider already loud enough, or a platform that
    // refused, all land here with nothing remembered, and
    // the correct action is to make no call at all. The client would also
    // refuse a null, but "we never touch a slider we did not move" is a
    // promise worth keeping in the one place that decides it.
    final previous = _volumeBeforeLadder;
    if (previous == null) return;
    _volumeBeforeLadder = null;
    await client.restoreAlarmVolume(previous);
  }

  /// The dying service isolate announces this too, but a teardown race must
  /// not leave a phantom "I'm awake" button or a claimed media session behind.
  Future<void> standDown() async {
    final hadLadder = state.wakeLadderLive;
    state = const RideAlerts();
    if (hadLadder) {
      await ref.read(rideServiceClientProvider).setMediaSession(false);
    }
    // ALWAYS, not only when a ladder was live. A ride torn down mid-alarm is
    // exactly the path that would otherwise leave the rider's phone at a
    // volume they never chose, and _followAlarmVolume is a no-op when we
    // raised nothing.
    await _followAlarmVolume(false);
  }
}

final rideAlertsProvider = NotifierProvider<RideAlertsNotifier, RideAlerts>(
  RideAlertsNotifier.new,
);

// ---------------------------------------------------------------------------
// Finished rides
// ---------------------------------------------------------------------------

/// The on-device journey history.
///
/// Opened lazily: the real factory needs path_provider, so a screen that never
/// looks at history never touches that channel. Tests override this with an
/// in-memory database.
///
/// UI ISOLATE ONLY. The service isolate does not open this file and never
/// writes a row; rides are recorded from the screen's teardown path, on this
/// connection. Worth stating because an earlier draft of
/// docs/design/riverpod-adoption.md claimed the opposite and drew a design
/// conclusion from it.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase.open();
  ref.onDispose(db.close);
  return db;
});

/// Finished rides, newest first.
///
/// autoDispose is the whole design: the history sheet is a modal, so this
/// lives exactly as long as the sheet is open and re-runs the query the next
/// time it opens. That is the "reads fresh on every open" behaviour the sheet
/// already had, with nothing left to remember. No invalidation wiring, and no
/// permanent query subscription for a screen that is rarely on.
final rideHistoryProvider = FutureProvider.autoDispose<List<JourneyRecord>>((
  ref,
) {
  return ref.watch(appDatabaseProvider).historyRides();
});

/// Distinct destinations by most recent ride, at most three.
///
/// This is what fills Screen 1's cards for a rider who never saves a route,
/// which is the whole point of the home screen's middle state: a non-saver
/// keeps the two-tap start forever. A destination someone rides daily appears
/// once, not once per ride.
///
/// An EMPTY list means no journey has ever completed, which is exactly the
/// first-run signal Screen 1 keys its empty state to. Screen 1's three states
/// hang on journeys COMPLETED, never on routes saved.
final recentDestinationsProvider =
    FutureProvider.autoDispose<List<JourneyRecord>>((ref) {
      return ref.watch(appDatabaseProvider).recentDestinations();
    });

/// Routes the rider chose to keep, newest first.
///
/// Screen 1's third state hangs on this. autoDispose for the same reason as
/// the history query: these screens are visited, not watched.
final savedRoutesProvider = FutureProvider.autoDispose<List<SavedRoute>>((ref) {
  return ref.watch(appDatabaseProvider).allSavedRoutes();
});

/// Whether onboarding has been completed, which is what decides the app's
/// entry screen.
///
/// NOT autoDispose: it is read at launch and again after onboarding finishes,
/// and a rebuild in between must not re-query and flash the wrong screen.
final onboardingSeenProvider = FutureProvider<bool>((ref) {
  return ref.watch(appDatabaseProvider).hasSeenOnboarding();
});

/// The iOS relaunch lifeline, behind a provider so a test can hand the app a
/// launch it never had.
///
/// See lib/services/relaunch_lifeline.dart. On Android and under a test
/// binding the real one answers "no lifeline" to everything, which is the
/// state the app has always been in and is never an error.
final relaunchLifelineProvider = Provider<RelaunchLifeline>(
  (ref) => const RelaunchLifeline(),
);

/// Whether the rider has said they set their phone brand's autostart
/// permission. Their word, and stored as their word.
final oemGuidanceDoneProvider = FutureProvider<bool>((ref) {
  return ref.watch(appDatabaseProvider).hasAcknowledgedOemGuidance();
});

/// THE RIDER'S WAKE TOGGLE ON SCREEN 4, for THIS ride only.
///
/// A PROVIDER RATHER THAN A FIELD, AND THAT IS THE WHOLE POINT. It lived as a
/// plain `bool wakeEnabled` on `RideOrchestration`, which is the HOST. Screen 4
/// lives in a pushed `MaterialPageRoute`, and a `setState` on the host does not
/// rebuild a pushed route: only a provider the route's own `Consumer` watches
/// does. So the badge redrew whenever `liveRideProvider` next happened to emit,
/// which mid-ride is on the next fix or tick, seconds later. The haptic fired
/// at once and the words changed later, which is exactly what "it is either
/// slow or unresponsive" describes.
///
/// The comment that used to sit on the field claimed the opposite, that a host
/// setState was "enough here", and named the identical earlier bug (punchlist
/// item 2, reported as "I can't toggle it") three lines above itself.
///
/// NOT PERSISTED, deliberately, for the reason `RideServiceClient
/// .setWakeEnabled` gives: the service re-arms at every Start, so a stored
/// "off" would outlive the journey it was meant for. [reset] is what keeps the
/// two ends agreeing at the start of a ride.
class WakeEnabledNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  // ignore: avoid_positional_boolean_parameters, it is a setter in all but name
  void set(bool enabled) => state = enabled;

  /// Back to armed, to match the service's own default at Start.
  void reset() => state = true;
}

/// Whether the wake alarm is armed for the ride now running. Always true at
/// the start of a ride; only the rider's own toggle changes it.
final wakeEnabledProvider = NotifierProvider<WakeEnabledNotifier, bool>(
  WakeEnabledNotifier.new,
);
