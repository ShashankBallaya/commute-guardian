import 'package:fl_location/fl_location.dart' as fl;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/app_database.dart';
import '../data/station_repository.dart';
import '../models/journey.dart';
import '../models/route_option.dart';
import '../models/station.dart';
import '../services/route_legs.dart';
import '../services/journey_suggestion.dart';
import 'ride_providers.dart';

/// The pre-ride half of the state model: the station network, what the rider
/// has picked, where they are, and the journey those imply.
///
/// Everything here is DERIVABLE. Kill the process and it all recomputes from
/// the station data plus two ids, which is why none of it is persisted and
/// none of it needs the service isolate. The unrecoverable half (the running
/// ride) is a separate provider with a different shape, seeded from the
/// service store. See docs/design/riverpod-adoption.md.

// ---------------------------------------------------------------------------
// The station network
// ---------------------------------------------------------------------------

/// The parsed 127-station network. Loaded once per process.
///
/// The service isolate loads its own copy; providers do not cross isolates and
/// this one has no idea the other exists.
final stationRepositoryProvider = FutureProvider<StationRepository>(
  (ref) => StationRepository.load(),
);

/// The pickers' list, sorted once rather than on every rebuild.
final stationsAlphabeticalProvider = Provider<List<Station>>((ref) {
  final repo = ref.watch(stationRepositoryProvider).valueOrNull;
  if (repo == null) return const [];
  return repo.stationsById.values.toList()
    ..sort((a, b) => a.name.compareTo(b.name));
});

// ---------------------------------------------------------------------------
// What the rider has picked
// ---------------------------------------------------------------------------

/// Who put the origin in the draft.
///
/// The draft has to hold this because an id alone cannot answer the one
/// question that matters when a fix lands: may this be corrected? An origin
/// the rider never chose is the app's guess about where they are, and a fix
/// knows that better. An origin they chose is not the app's business.
enum OriginSource {
  /// The rider chose it: in the picker, or by pressing Start on it.
  picked,

  /// The app filled it in: from a GPS fix, or from where the last ride ended.
  defaulted,
}

/// The origin and destination the rider has chosen, and nothing else.
///
/// Two nullable ids is nearly the whole of it: a draft is not a Journey, it is
/// what a Journey gets planned FROM.
class JourneyDraft {
  const JourneyDraft({
    this.originId,
    this.destinationId,
    this.originSource = OriginSource.defaulted,
    this.routeChainIds,
  });

  final String? originId;
  final String? destinationId;

  /// The corridor the rider chose, or null for the ordinary route.
  ///
  /// C7c, AND THE SCREEN'S HALF OF IT. Two ids do not name a route, so a UI
  /// that plans from the endpoints alone can draw a different corridor from
  /// the one the service is riding. That matters more than a wrong picture:
  /// Screen 4 indexes the SERVICE's own reachedIndex into this chain, and the
  /// wake alert names `chain[reached]`. Two corridors of the same length would
  /// name a station on a line she is not on.
  ///
  /// CLEARED BY EITHER PICK, in [setOrigin] and [setDestination]. A route
  /// chosen for one pair of stations is not a route for another.
  final List<String>? routeChainIds;

  /// Only meaningful while [originId] is non-null.
  final OriginSource originSource;
}

class JourneyDraftNotifier extends Notifier<JourneyDraft> {
  @override
  JourneyDraft build() => const JourneyDraft();

  /// Explicit setters rather than copyWith: both fields are nullable and both
  /// are legitimately cleared, which copyWith cannot express without a
  /// sentinel.
  ///
  /// Every caller of this is the rider speaking, either through the picker or
  /// through the service store restoring a ride they started, so it marks the
  /// origin PICKED and puts it beyond the reach of a fix.
  void setOrigin(String? id) => state = JourneyDraft(
    originId: id,
    destinationId: state.destinationId,
    originSource: OriginSource.picked,
    // CLEARED IN WRITING, not by omission. A route chosen for one pair of
    // stations is not a route for another, and a rule kept only by a field
    // that nobody remembered to copy is the shape of the bug C7c exists to
    // close.
    routeChainIds: null,
  );

  void setDestination(String? id) => state = JourneyDraft(
    originId: state.originId,
    destinationId: id,
    originSource: state.originSource,
    routeChainIds: null,
  );

  /// The whole draft at once, for a ride that already exists.
  ///
  /// ONE CALL RATHER THAN THREE SETTERS IN A FIXED ORDER. Restoring used to be
  /// setOrigin, then setDestination, then [setChosenRoute], with a comment
  /// warning that either endpoint setter clears the corridor. That is a rule
  /// kept by comment, which is exactly what C7c is about: get the order wrong
  /// and the screen plans a different corridor from the one the service is
  /// riding, then indexes the service's own reachedIndex into it.
  ///
  /// THE ORIGIN IS THE RIDER'S, as it is through [setOrigin]: this is a ride
  /// she started, so no later fix may walk it along the line behind the train.
  void restore({
    required String? originId,
    required String? destinationId,
    required List<String>? routeChainIds,
  }) => state = JourneyDraft(
    originId: originId,
    destinationId: destinationId,
    originSource: OriginSource.picked,
    routeChainIds: routeChainIds,
  );

  /// The corridor the rider chose, set AFTER both ends, because either setter
  /// clears it. Null is the ordinary route, which is every ride that never
  /// opened a picker.
  void setChosenRoute(List<String>? routeChainIds) => state = JourneyDraft(
    originId: state.originId,
    destinationId: state.destinationId,
    originSource: state.originSource,
    routeChainIds: routeChainIds,
  );

  /// After a ride ends: the next one usually starts where the last finished,
  /// so the origin carries over (when the ride provably got there) and the
  /// destination is always cleared for a fresh pick.
  ///
  /// DEFAULTED, not picked. The rider did not ask to depart from where they
  /// arrived, the app assumed it, and [defaultOriginTo] may correct it.
  void resetAfterRide({String? originId}) =>
      state = JourneyDraft(originId: originId);

  /// The rider pressed Start on this origin, so it is their choice now
  /// whatever put it there, and no later fix may move it.
  ///
  /// Without this, a ride begun from a GPS-filled origin would keep a
  /// correctable origin for its whole length, and the streamed fixes that keep
  /// the status chip alive would walk the origin along the line behind the
  /// train.
  void confirmOrigin() {
    if (state.originId == null) return;
    // THROUGH [restore], NOT [setOrigin], and the difference is a real bug.
    // This is not an endpoint CHANGE, it only marks the origin as the rider's
    // own. Running setOrigin here dropped a chosen corridor, and start() calls
    // this, so pressing Start would have replanned the ordinary route while
    // the service rode the chosen one.
    restore(
      originId: state.originId,
      destinationId: state.destinationId,
      routeChainIds: state.routeChainIds,
    );
  }

  /// Fills the origin from a fix, and corrects one the APP filled in.
  ///
  /// A choice of the rider's is never touched. A default is, and that is the
  /// 9 Aug bug: a bench ride ended at Shahad, the turnaround left Shahad in the
  /// draft, and the rider then stood at Kalyan. The chip read Kalyan from a real
  /// fix while the draft still said Shahad, so the ride planned from Shahad,
  /// invented an interchange, and fired the wake ladder 30 seconds in. A false
  /// alarm is the one thing that teaches a rider to ignore the voice meant to
  /// wake them. A fix knows where the rider IS; a leftover default only knows
  /// where they WERE.
  ///
  /// Returns whether the draft changed.
  bool defaultOriginTo(String stationId) {
    if (state.originId != null && state.originSource == OriginSource.picked) {
      return false;
    }
    // Already the answer. Skipped rather than rewritten because a new draft
    // object replans the journey, and a stationary rider streams fixes.
    if (state.originId == stationId) return false;
    state = JourneyDraft(
      originId: stationId,
      destinationId: state.destinationId,
    );
    return true;
  }
}

final journeyDraftProvider =
    NotifierProvider<JourneyDraftNotifier, JourneyDraft>(
      JourneyDraftNotifier.new,
    );

// ---------------------------------------------------------------------------
// The journey those imply
// ---------------------------------------------------------------------------

/// A planned journey, or why the draft cannot become one. Both null before the
/// rider has picked both ends.
class PlannedJourney {
  const PlannedJourney({this.journey, this.error});

  final Journey? journey;
  final String? error;
}

/// The plan. A pure function of the draft and the station data, so it is a
/// plain Provider: there is no state to hold, nothing to persist, and nothing
/// that process death could lose. Recomputes whenever either input changes,
/// which is what the old _replan() call scattered through the widget did by
/// hand.
final plannedJourneyProvider = Provider<PlannedJourney>((ref) {
  final repo = ref.watch(stationRepositoryProvider).valueOrNull;
  final draft = ref.watch(journeyDraftProvider);
  final originId = draft.originId;
  final destinationId = draft.destinationId;
  if (repo == null || originId == null || destinationId == null) {
    return const PlannedJourney();
  }
  try {
    return PlannedJourney(
      // ALONG THE CHOSEN CORRIDOR. This plan is what Screen 4 draws, what the
      // wake alert indexes the service's reachedIndex into, and what Screen 5
      // names, so it has to be the ride the service is actually running.
      journey: repo.planner.planAlong(
        originId: originId,
        destinationId: destinationId,
        routeChainIds: draft.routeChainIds,
      ),
    );
  } catch (error) {
    return PlannedJourney(
      error: error is ArgumentError
          ? '${error.message}'
          : 'Cannot plan this ride.',
    );
  }
});

/// Every genuinely different way to make the drafted journey, best first.
///
/// C7c, THE PICKER'S SOURCE. ADR 0004: the planner stops being the thing that
/// decides and becomes the thing that enumerates.
///
/// A PLAIN Provider, like [plannedJourneyProvider] and for the same reason:
/// it is a pure function of the draft and the station data, with nothing to
/// persist and nothing process death could lose.
///
/// EMPTY ON EVERY FAILURE, never an error state. A rider whose journey cannot
/// be enumerated still has a plan (that is [plannedJourneyProvider]'s job, and
/// it reports its own error), so the only thing this can usefully say is "no
/// choice to offer", which is also what it says for the ordinary single-route
/// ride. One caller, one meaning, no branch that a picker has to render.
///
/// HOW OFTEN THIS FIRES, MEASURED 10 SEP 2026 rather than guessed, over 809
/// sampled origin-destination pairs across the whole network:
///
///     1 route    395 pairs   49 %   the picker never appears
///     2 routes   322 pairs   40 %
///     3 routes    90 pairs   11 %
///     4 routes     2 pairs    0.2 %
///
/// TWO THINGS FALL OUT OF THAT TABLE. **ADR 0004's cap of six is unreachable**,
/// so it is deliberately not implemented: the worst pair on the whole network
/// is Vasai Road to Seawoods at four, and a cap that can never bind is a line
/// of code that can only ever be wrong later. The ADR called it "not a
/// principle, just a number that matches the reference", and the reference was
/// m-Indicator rather than our own planner.
///
/// And **the picker fires on about half of all journeys**, which is the number
/// to watch once riders have it. A rider's own commute is one pair: either she
/// is never asked, or she is asked every single ride, twice a day. If that
/// second group complains, the fix is remembering her choice per pair, not
/// moving the question back inside the three second window.
///
/// COST: about 200 ms in the worst case measured for ADR 0004, on a screen
/// that appears once per ride. Computed on demand, never shipped as a table:
/// a route table would be a second source of truth beside the station JSON
/// that `tool/build_stations.py` generates from OSM, and the two would drift
/// the first time a station was renamed.
final routeOptionsProvider = Provider<List<RouteOption>>((ref) {
  final repo = ref.watch(stationRepositoryProvider).valueOrNull;
  final draft = ref.watch(journeyDraftProvider);
  final originId = draft.originId;
  final destinationId = draft.destinationId;
  if (repo == null || originId == null || destinationId == null) {
    return const [];
  }
  try {
    return repo.planner.planAlternatives(
      originId: originId,
      destinationId: destinationId,
    );
  } catch (_) {
    return const [];
  }
});

// ---------------------------------------------------------------------------
// Where the rider is
// ---------------------------------------------------------------------------

/// What the status chip currently knows about where the rider is.
enum GpsState { locating, located, unavailable }

class NearestStation {
  const NearestStation(
    this.state, {
    this.stationName,
    this.stationId,
    this.accuracyM,
  });

  /// How sure the phone was of the fix that named the station, in metres.
  final double? accuracyM;

  final GpsState state;
  final String? stationName;

  /// The station's id, published beside its name so anything keyed on WHERE
  /// THE RIDER IS reads the same answer the chip shows.
  ///
  /// The alternative was to read the journey DRAFT's origin, which is wrong in
  /// a way worth naming: the draft is what the rider has picked, so a
  /// suggestion keyed on it would follow their edits around the picker instead
  /// of following them around the network.
  final String? stationId;
}

/// How to get a one-shot fix. A provider so tests can override it: the real
/// plugin's channel never answers under the widget-test binding (it neither
/// resolves nor throws), which would pin the chip on "Locating..." forever.
typedef FixAcquirer = Future<fl.Location> Function();

final fixAcquirerProvider = Provider<FixAcquirer>((ref) => _acquireFixLive);

Future<fl.Location> _acquireFixLive() async {
  if (!await fl.FlLocation.isLocationServicesEnabled) {
    throw StateError('Location services are off.');
  }
  // Bounded: without a limit an indoor acquisition can wait forever.
  return fl.FlLocation.getLocation(
    accuracy: fl.LocationAccuracy.balanced,
    timeLimit: const Duration(seconds: 8),
  );
}

class NearestStationNotifier extends Notifier<NearestStation> {
  /// Worst fix we will name a station from. A fix vaguer than this says
  /// nothing useful about which platform the rider is on.
  static const maxOriginAccuracyM = 500.0;

  /// How far from a station the rider can be and still be plausibly setting
  /// off from it. Generous on purpose (people open the app on the walk in),
  /// but it rules out a fix that is not near the network at all.
  static const maxOriginDistanceM = 3000.0;

  @override
  NearestStation build() => const NearestStation(GpsState.locating);

  /// A ride starts where the rider is standing, so default the origin to the
  /// nearest station rather than making them find it in a list of 127.
  Future<void> locate() async {
    if (ref.read(stationRepositoryProvider).valueOrNull == null) return;
    // Shown while acquiring, so the chip never keeps claiming an old position
    // during a slow fix (it sat on the pre-ride station through the whole
    // post-ride acquisition on the 13 Jul bench).
    state = const NearestStation(GpsState.locating);
    try {
      final location = await ref.read(fixAcquirerProvider)();
      applyFix(location.latitude, location.longitude, location.accuracy);
    } catch (_) {
      // No fix in time. The picker is the fallback, so this is not an error.
      state = const NearestStation(GpsState.unavailable);
    }
  }

  /// Names the nearest station from a fix: updates the chip, and fills or
  /// corrects the origin unless the rider picked it (see [defaultOriginTo]).
  /// The ONE GATE for every fix source, live GPS or the service stream.
  /// Returns whether the fix could name a station.
  ///
  /// Only from a fix worth trusting. The nearest station to a vague fix is a
  /// guess, and a wrong guess here silently plans a ride the rider is not on,
  /// which is worse than not guessing: leave the field empty and let them
  /// pick. The thresholds are judgement calls rather than measurements.
  bool applyFix(double lat, double lng, double accuracyM) {
    final repo = ref.read(stationRepositoryProvider).valueOrNull;
    if (repo == null) return false;
    if (accuracyM > maxOriginAccuracyM) {
      state = const NearestStation(GpsState.unavailable);
      return false;
    }

    final nearest = repo.nearestStation(lat, lng);
    if (repo.distanceToM(nearest, lat, lng) > maxOriginDistanceM) {
      // Position known but nowhere near the network. The chip has no station
      // to name, and admitting that beats keeping a stale one on screen.
      state = const NearestStation(GpsState.unavailable);
      return false;
    }

    state = NearestStation(
      GpsState.located,
      stationName: nearest.name,
      stationId: nearest.id,
      accuracyM: accuracyM,
    );
    ref.read(journeyDraftProvider.notifier).defaultOriginTo(nearest.id);
    return true;
  }
}

final nearestStationProvider =
    NotifierProvider<NearestStationNotifier, NearestStation>(
      NearestStationNotifier.new,
    );

/// What the app thinks the rider is about to do, or null, which is the normal
/// answer. See [JourneySuggester] for why most of its rules are about silence.
///
/// Watches the nearest station, so it appears the moment a fix lands and
/// disappears if the rider walks to a different platform. It is a RANKING over
/// their own completed rides, never a prediction, and it decides nothing: the
/// card it feeds behaves exactly like every other card on Screen 1.
final journeySuggestionProvider = FutureProvider.autoDispose<JourneySuggestion?>(
  (ref) async {
    final at = ref.watch(nearestStationProvider).stationId;
    if (at == null) return null;

    final db = ref.watch(appDatabaseProvider);
    // A wider window than the recent-destination cards use: a habit is counted
    // over weeks, not over the last three journeys.
    final rides = await db.recent(limit: 200);
    final saved = await db.allSavedRoutes();
    SavedRoute? home;
    for (final route in saved) {
      if (route.label.toLowerCase() == 'home') {
        home = route;
        break;
      }
    }

    return const JourneySuggester().suggest(
      history: [
        for (final ride in rides)
          if (ride.reachedDestination)
            PastRide(
              originId: ride.originId,
              destinationId: ride.destinationId,
              destinationName: ride.destinationName,
              startedAt: ride.startedAt,
            ),
      ],
      atStationId: at,
      now: DateTime.now(),
      homeDestinationId: home?.destinationStationId,
    );
  },
);

/// The lines a ride between two stations runs on, in travel order, for the
/// small route picture beside a destination.
///
/// EMPTY WHENEVER THERE IS NOTHING TRUE TO DRAW: no fix yet, already there, or
/// no route at all. A picture is an extra, so nothing here may throw at a row a
/// rider is about to press.
final rideLinesProvider =
    Provider.family<List<String>, ({String? from, String to, String? via})>((
      ref,
      ride,
    ) {
      final repo = ref.watch(stationRepositoryProvider).valueOrNull;
      final from = ride.from;
      if (repo == null || from == null || from == ride.to) return const [];
      try {
        // A ride that went another way is drawn the way it went, or not at all.
        final via = ride.via;
        final journey = via == null
            ? repo.planner.plan(originId: from, destinationId: ride.to)
            : repo.planner
                  .planAlternatives(originId: from, destinationId: ride.to)
                  .firstWhere((option) => option.viaLabel == via)
                  .journey;
        return [
          for (final leg in journeyLegs(journey, repo.linesById)) leg.lineId,
        ];
      } catch (_) {
        return const [];
      }
    });

/// The line this rider rides most, for the colour of the screens that belong to
/// no ride (Settings). Null before a first ride.
///
/// `autoDispose`, so it is read again each time such a screen opens.
final mostRiddenLineProvider = FutureProvider.autoDispose<String?>((ref) async {
  final rides = await ref.watch(appDatabaseProvider).recent(limit: 60);
  final count = <String, int>{};
  for (final ride in rides) {
    final lines = ref.read(
      rideLinesProvider((
        from: ride.originId,
        to: ride.destinationId,
        via: ride.viaLabel,
      )),
    );
    for (final line in lines) {
      count[line] = (count[line] ?? 0) + 1;
    }
  }
  if (count.isEmpty) return null;
  return count.entries.reduce((a, b) => b.value > a.value ? b : a).key;
});
