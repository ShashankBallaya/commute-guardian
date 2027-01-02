import '../models/journey.dart';
import '../models/line.dart';
import '../models/route_option.dart';
import '../models/station.dart';

/// Plans a [Journey] between two stations over the real line network.
///
/// This replaced the hardcoded Phase 0 ride constants. Given only an origin and a
/// destination it works out which trains to take, where to change, which stations
/// will be passed on the way, and where the overshoot safety net sits, all of which
/// used to be hand-authored per ride.
///
/// Riders care far more about not changing trains than about a stop or two of
/// distance (a change at a Mumbai interchange means fighting through a crowded
/// footbridge with luggage), so the search minimizes CHANGES first and only then
/// stations travelled.
class JourneyPlanner {
  JourneyPlanner({
    required this.stationsById,
    required this.linesById,
    this.throughServices = const [],
    this.walkInterchanges = const [],
    this.endpointOnlyWalkInterchanges = const [],
    this.walkCrossings = const {},
  });

  final Map<String, Station> stationsById;
  final Map<String, Line> linesById;

  /// Pairs of line ids one physical train continues across (the Kasara branch
  /// onto the Central trunk at Kalyan). Crossing between them is free in the
  /// search and never announced. Declared in the station data, NOT inferred:
  /// inferring it from the shared "Central" short name silently merged the
  /// Kasara and Karjat branches too, and no train runs branch to branch.
  final List<List<String>> throughServices;

  /// Station pairs joined by a foot overbridge that commuters change lines
  /// over: Dadar Central to Dadar Western is THE Mumbai interchange move, and
  /// without it the Central and Western corridors barely connect, sending
  /// Shahad -> Borivali around via the hourly Vasai MEMU. Walking across costs
  /// one change, like any other interchange.
  final List<List<String>> walkInterchanges;

  /// The rails a rider physically crosses between the halves of a walk
  /// interchange, keyed `nearId|farId` in the same order as
  /// [walkInterchanges]. Curated from the ground; see `WALK_CROSSINGS` in
  /// `tool/build_stations.py`.
  ///
  /// The planner does not route with this. It only hands it to the ride, where
  /// [RideProgress] uses which SIDE of the rails the rider stands on to tell
  /// the two halves apart, because 450 m fences 207 m apart cannot. Sparse on
  /// purpose: a pair with no line announces its far half on arrival at the
  /// near one, which is what every pair did before.
  final Map<String, List<(double, double)>> walkCrossings;

  /// Walk interchanges a rider only uses when they are ALREADY standing at one
  /// end of them, never as a through interchange on a longer journey.
  ///
  /// Parel to Prabhadevi is the only one today, and the reason is a fact about
  /// Mumbai rather than about geometry: both are slow-only halts, and Dadar is
  /// where the fast locals stop. Coming from Churchgate or Mumbai Central,
  /// Prabhadevi arrives one stop BEFORE Dadar Western, so ranking equal-change
  /// routes by stations travelled picked the Parel bridge and saved a single
  /// stop on a slow train by changing where no fast train calls. Reported
  /// 25 Aug 2026 by the owner, who put it plainly: the common thing in Mumbai
  /// is to go to the biggest station, because there you get both fast and slow.
  ///
  /// Standing AT Parel or Prabhadevi is the case this does not touch. Then the
  /// bridge is exactly what a rider uses, so it stays available whenever one of
  /// its two stations is the journey's own origin or destination.
  final List<List<String>> endpointOnlyWalkInterchanges;

  late final Set<String> _throughKeys = {
    for (final pair in throughServices) _pairKey(pair[0], pair[1]),
  };

  late final Map<String, String> _walkPartner = {
    for (final pair in walkInterchanges) ...{
      pair[0]: pair[1],
      pair[1]: pair[0],
    },
  };

  late final Set<String> _endpointOnlyWalkKeys = {
    for (final pair in endpointOnlyWalkInterchanges) _pairKey(pair[0], pair[1]),
  };

  static String _pairKey(String a, String b) =>
      a.compareTo(b) <= 0 ? '$a|$b' : '$b|$a';

  /// Whether riding from [lineId] onto [otherLineId] is the same physical train.
  bool _runsThrough(String lineId, String otherLineId) =>
      lineId == otherLineId ||
      _throughKeys.contains(_pairKey(lineId, otherLineId));

  Journey plan({required String originId, required String destinationId}) {
    _refuseImpossible(originId, destinationId);

    // ONE SEARCH, TWO CALLERS. [planAlternatives] runs the same thing under
    // different rules, so it lives in [_planFor] and this method is the
    // ordinary rules plus the errors a caller of `plan` already expects.
    final result = _planFor(originId, destinationId);
    if (result == null) {
      throw ArgumentError('No route from $originId to $destinationId');
    }
    return result.journey;
  }

  /// The pairs that are not a journey at all, thrown for before any search
  /// runs. Shared so [planAlternatives] refuses exactly what [plan] refuses.
  void _refuseImpossible(String originId, String destinationId) {
    final origin = stationsById[originId];
    final destination = stationsById[destinationId];
    if (origin == null) {
      throw ArgumentError('Unknown origin station: $originId');
    }
    if (destination == null) {
      throw ArgumentError('Unknown destination station: $destinationId');
    }
    if (originId == destinationId) {
      throw ArgumentError('Origin and destination are the same: $originId');
    }
    // STANDING AT ONE END OF A FOOT OVERBRIDGE, THE OTHER END IS A WALK, NOT A
    // RIDE. A rider at Dadar Central asking for Dadar Western wants to cross
    // the bridge, and there is no train that does it: the planner would send
    // them on a loop through Mahim or Kurla to arrive back where they started.
    // Owner, 25 Aug 2026. The destination picker should not offer it either;
    // this is the safety net under that, not a replacement for it.
    if (_walkPartner[originId] == destinationId) {
      throw ArgumentError(
        'No ride from $originId to $destinationId: they are two sides of one '
        'foot overbridge, so this is a walk rather than a journey.',
      );
    }
  }

  /// The route the rider actually chose, found again from the ids a store
  /// could hold.
  ///
  /// C7c, SECOND HALF. [planAlternatives] lets a rider pick the other
  /// corridor; this is what makes the pick survive. The route is re-derived
  /// from origin and destination on every resume and every iOS relaunch, so
  /// without this a rider who chose Thane is handed Vashi after an OS kill and
  /// is then woken against a chain she is not riding. That is the Prabhadevi
  /// trap `344b1a5` closed, one level up: there the app was wrong about a
  /// station, here it would be wrong about the whole corridor.
  ///
  /// IT SEARCHES RATHER THAN RECONSTRUCTS, and that is the design. A [Journey]
  /// carries interchanges, platforms, spoken line names and walk crossings,
  /// none of which is recoverable from a list of station ids. Rebuilding one
  /// from a store would be a second, quieter planner that drifts from this
  /// one. So the ids are a KEY, not a payload: they select among the answers
  /// this planner gives today.
  ///
  /// THE CHAIN IS THE KEY BECAUSE IT IS EXACT. Interchange stations look like
  /// a smaller key and are not a safe one: [planAlternatives] bans a LINE
  /// rather than a change station, so two alternatives can change at the same
  /// place and still be different rides.
  ///
  /// EVERY FAILURE FALLS BACK TO [plan], never to an exception. Station data
  /// is regenerated from OSM and ships inside the app, so a stored chain can
  /// outlive the network it was planned on. A resume that threw would cost the
  /// rider the whole ride. The default route is wrong about the corridor and
  /// right about the destination, which is the safe direction to be wrong in.
  ///
  /// [routeChainIds] null or empty is the ORDINARY ride, and always will be
  /// for a rider who never opens a picker.
  Journey planAlong({
    required String originId,
    required String destinationId,
    required List<String>? routeChainIds,
  }) {
    if (routeChainIds == null || routeChainIds.isEmpty) {
      return plan(originId: originId, destinationId: destinationId);
    }
    final List<Journey> routes;
    try {
      routes = [
        for (final option in planAlternatives(
          originId: originId,
          destinationId: destinationId,
        ))
          option.journey,
      ];
    } catch (_) {
      // Refused or unplannable now. plan() throws the error the caller
      // already handles, rather than a new one from in here.
      return plan(originId: originId, destinationId: destinationId);
    }
    for (final route in routes) {
      if (sameChain(route.chain.map((s) => s.id).toList(), routeChainIds)) {
        return route;
      }
    }
    return plan(originId: originId, destinationId: destinationId);
  }

  /// Every genuinely different way to make this journey, BEST FIRST.
  ///
  /// C7c, and ADR 0004 is the argument. [plan] answers with one route and
  /// never says that there was a choice, which is a correctness bug with a
  /// safety hole under it: a rider who takes the other corridor is riding a
  /// chain the app is not watching. Her words, in Ghansoli: "I can go to CST
  /// through Vashi and through Thane. My choice kaha se jau."
  ///
  /// THE FIRST ELEMENT IS ALWAYS [plan]'s OWN ANSWER, unchanged. Offering a
  /// choice must not move what a rider who never looks already gets, and this
  /// method is additive for exactly that reason: no existing caller changes
  /// behaviour by its existence.
  ///
  /// FREQUENCY IS A LABEL HERE, NOT A FILTER, which is the whole of defect B.
  /// The Vasai MEMU is not ranked and rejected today, it is never searched:
  /// [_findLegs] allows low-frequency lines only as a fallback, when a station
  /// is otherwise unreachable. Vasai Road to Kalyan is 38 stations down
  /// through Dadar and back out, against ten across the top, and no ranking
  /// rule can reach that because it is not a ranking problem.
  ///
  /// BANNING THE CORRIDOR IS WHAT SURFACES IT, and that fell out of a mutation
  /// rather than a design. A second generator that simply re-ran the search
  /// with low-frequency lines allowed was written first; deleting it broke
  /// nothing, because forbidding the Western line already drops the search
  /// into its own low-frequency fallback and finds the MEMU. Two generators
  /// where one will do is a second thing to keep true.
  /// [Line.lowFrequency] is what the picker labels the result with.
  List<RouteOption> planAlternatives({
    required String originId,
    required String destinationId,
  }) {
    // Refuses an unknown or impossible pair exactly as [plan] does, and ONE
    // search answers both what the best route is and which corridors it used.
    // Calling plan() here and searching again for the lines was two full
    // breadth-first sweeps of the network on the rider's own tap.
    _refuseImpossible(originId, destinationId);
    final bestPlan = _planFor(originId, destinationId);
    if (bestPlan == null) {
      throw ArgumentError('No route from $originId to $destinationId');
    }
    final bestLines = bestPlan.lineIds;
    final routes = <RouteOption>[_option(bestPlan)];

    // ANOTHER CORRIDOR MEANS ANOTHER LINE, which is why the variations ban a
    // LINE rather than an interchange.
    //
    // Banning the change station was the obvious idea and it is too weak to
    // find what she asked for. Ghansoli to CSMT changes at Sanpada; forbid
    // Sanpada and the search simply changes at Vashi instead, one stop along
    // the same corridor, and hands her the same ride with a different label.
    // Forbidding the Harbour line itself is what puts her on the Thane route,
    // and it is also what the checklist means by "another corridor or another
    // interchange, not one ride relabelled".
    for (final lineId in bestLines) {
      final other = _planFor(originId, destinationId, bannedLineIds: {lineId});
      if (other == null) continue;
      if (routes.any((known) => _sameRoute(known.journey, other.journey))) {
        continue;
      }
      routes.add(_option(other));
    }

    return routes;
  }

  /// Wraps one search result with the facts a rider chooses on.
  ///
  /// BOTH LABELS COME OUT OF THE SEARCH THAT FOUND THE ROUTE, never out of a
  /// second pass over it. `lineIds` is already computed here and was being
  /// dropped on the floor; the interchange stations are already resolved on the
  /// journey. Nothing in here can disagree with the route it describes.
  RouteOption _option(({Journey journey, Set<String> lineIds}) plan) =>
      RouteOption(
        journey: plan.journey,
        via: [
          for (final interchange in plan.journey.interchanges)
            ?stationsById[interchange.stationId],
        ],
        lowFrequency: plan.lineIds.any(
          (id) => linesById[id]?.lowFrequency ?? false,
        ),
      );

  /// Two routes a rider would call the same ride.
  ///
  /// THE CHAIN, NOT THE LEGS. Two searches can describe one journey with
  /// different leg boundaries (a through service split at Kalyan, say) and
  /// arrive at the same list of stations in the same order. What a rider sees
  /// out of the window is the chain, so the chain is what decides whether she
  /// is being offered a real choice or one ride relabelled.
  bool _sameRoute(Journey a, Journey b) => sameChain(
    a.chain.map((s) => s.id).toList(),
    b.chain.map((s) => s.id).toList(),
  );

  /// Two chains a rider would call the same ride.
  ///
  /// PUBLIC, so the service isolate can ask the same question when it logs a
  /// route it could not honour. It already holds a planner on that code path,
  /// so a private copy over there would be two spellings of one rule in two
  /// files that must stay in step.
  bool sameChain(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// [plan]'s search, minus the validation, so alternatives can run it again
  /// under different rules. Null where this variation finds nothing.
  ({Journey journey, Set<String> lineIds})? _planFor(
    String originId,
    String destinationId, {
    Set<String> bannedLineIds = const {},
  }) {
    // BOTH HALVES OF A WALK INTERCHANGE ARE THE SAME PLACE TO A RIDER.
    //
    // "Dadar" is one station in a Mumbai head, and two rows in this data: DR on
    // Central and DDR on Western. A rider on a Central train who picks the
    // Western one has asked for a station their train does not call at, and the
    // planner used to answer literally, sending them past Dadar to change at
    // Parel. So the SIDE is the planner's to choose, not the rider's: plan to
    // each half and keep the better route. Reported 25 Aug 2026.
    //
    // The origin needs no such resolution. It comes from GPS rather than from a
    // list, and a rider standing at Dadar Western really is at Dadar Western;
    // walking across is a real first move, and the search now offers it.
    final candidates = <String>[
      destinationId,
      ?_walkPartner[destinationId],
    ].where((id) => id != originId).toList();

    List<_Leg>? best;
    String? bestId;
    for (final candidate in candidates) {
      // An hourly MEMU is not the route most riders would choose, so plan
      // without the low-frequency lines first and fall back to them when
      // nothing else reaches (Kharbao, Nilaje and friends live on them, and
      // a banned corridor puts an ordinary journey in the same position).
      final legs =
          _findLegs(
            originId,
            candidate,
            allowLowFrequency: false,
            bannedLineIds: bannedLineIds,
          ) ??
          _findLegs(
            originId,
            candidate,
            allowLowFrequency: true,
            bannedLineIds: bannedLineIds,
          );
      if (legs == null) continue;
      if (best == null || _isBetter(legs, best)) {
        best = legs;
        bestId = candidate;
      }
    }
    if (best == null || bestId == null) return null;
    // THE RIDER'S OWN PICK TRAVELS WITH THE PLAN. `bestId` is the platform the
    // train puts them on; `destinationId` is what they tapped, and the two
    // differ across a foot overbridge. Passing only the first is what made the
    // Parel-for-Prabhadevi substitution silent.
    //
    // The lines come back too, because a Journey does not record them and
    // [planAlternatives] needs to know which corridors this route used in
    // order to look for another one.
    return (
      journey: _buildJourney(best, originId, bestId, destinationId),
      lineIds: {for (final leg in best) leg.lineId},
    );
  }

  /// Fewer changes wins; a tie goes to the shorter ride. The same order the
  /// search itself uses, applied across the two halves of a walk interchange.
  bool _isBetter(List<_Leg> candidate, List<_Leg> incumbent) {
    if (candidate.length != incumbent.length) {
      return candidate.length < incumbent.length;
    }
    return _stationsTravelled(candidate) < _stationsTravelled(incumbent);
  }

  /// Breadth-first search over the network, expanded one CHANGE OF TRAIN at a
  /// time rather than one station at a time, so the first route to reach the
  /// destination has by construction the fewest changes. Among routes with the
  /// same number of changes, the shortest ride wins.
  List<_Leg>? _findLegs(
    String originId,
    String destinationId, {
    required bool allowLowFrequency,
    // A CORRIDOR THIS SEARCH MAY NOT USE. Empty for every ordinary plan;
    // [planAlternatives] sets it to find the other way round.
    Set<String> bannedLineIds = const {},
  }) {
    var frontier = <List<_Leg>>[
      for (final lineId in _linesThrough(
        originId,
        allowLowFrequency,
        bannedLineIds,
      ))
        [_Leg(lineId: lineId, fromId: originId, toId: originId)],
    ];
    // Boarding a given line at a given station is worth doing once: arriving
    // there again with more changes behind us can never be better.
    final seen = <String>{
      for (final lineId in _linesThrough(
        originId,
        allowLowFrequency,
        bannedLineIds,
      ))
        '$originId@$lineId',
    };

    // The rider's FIRST move can be a walk rather than a ride. Standing at
    // Dadar Western bound for Kalyan, nobody rides a Western train anywhere:
    // they cross the bridge to Dadar Central and board there.
    //
    // `_rideOut` never lets a leg end where it began, so without this the
    // origin's own bridge is not in the search space at all, and the planner
    // has to ride at least one station before any walk is offered. From Dadar
    // Western that made one stop to Prabhadevi and the Parel bridge the
    // cheapest legal route: the same number of changes, one station longer,
    // and not what any rider does. Found 25 Aug 2026.
    var firstRound = true;

    while (frontier.isNotEmpty) {
      // Everywhere reachable without getting off the train.
      final reached = <List<_Leg>>[];
      for (final route in frontier) {
        reached.addAll(_rideOut(route, seen, allowLowFrequency, bannedLineIds));
      }

      // Done if any of them is the destination. Take the shortest, since they all
      // cost the same number of changes.
      final arrivals = reached
          .where((r) => r.last.toId == destinationId)
          .toList();
      if (arrivals.isNotEmpty) {
        arrivals.sort(
          (a, b) => _stationsTravelled(a).compareTo(_stationsTravelled(b)),
        );
        return arrivals.first;
      }

      // Shortest routes claim change points first. Without this, which of two
      // equally-convenient boardings survives the `seen` filter is iteration
      // order, and the 12 Jul field data showed the loser: a chain that rode
      // past Kopar to Diva and doubled back through Kopar on the Vasai line.
      reached.sort(
        (a, b) => _stationsTravelled(a).compareTo(_stationsTravelled(b)),
      );

      // Not reachable on this many changes, so change trains once more, wherever
      // a change is possible, and search again. A change point is the station
      // the leg ends at, and also its walk partner across the foot overbridge
      // when it has one (get off at Dadar, walk to Dadar Western).
      final next = <List<_Leg>>[];
      // On the first pass the un-ridden origin legs are change candidates too,
      // which is what puts "walk across before boarding anything" on the table.
      for (final route in [if (firstRound) ...frontier, ...reached]) {
        final leg = route.last;
        var walkTo = _walkPartner[leg.toId];
        // An endpoint-only bridge is available only when the rider is actually
        // at one of its ends, which means one of its two stations has to be
        // this journey's own origin or destination. Mid-journey it is not a
        // route anybody takes.
        if (walkTo != null &&
            _endpointOnlyWalkKeys.contains(_pairKey(leg.toId, walkTo)) &&
            leg.toId != originId &&
            leg.toId != destinationId &&
            walkTo != originId &&
            walkTo != destinationId) {
          walkTo = null;
        }
        for (final boardAt in [leg.toId, ?walkTo]) {
          for (final lineId in _linesThrough(
            boardAt,
            allowLowFrequency,
            bannedLineIds,
          )) {
            // Staying on a through service is not a change; but a through
            // relationship cannot survive a walk to a different station.
            if (boardAt == leg.toId && _runsThrough(lineId, leg.lineId)) {
              continue;
            }
            if (!seen.add('$boardAt@$lineId')) continue;
            next.add([
              ...route,
              _Leg(lineId: lineId, fromId: boardAt, toId: boardAt),
            ]);
          }
        }
      }
      frontier = next;
      firstRound = false;
    }

    return null;
  }

  /// Every station [route] reaches WITHOUT the rider changing train.
  ///
  /// That is not the same as "without leaving the current line". A Kasara train
  /// runs through Kalyan and carries on down the trunk to CSMT while the rider
  /// sits still, so this also follows any line declared as through-running with
  /// the current one, at no cost. That is what makes Shahad to Dombivli come out
  /// as the one train it actually is. Note the through hop only fires at
  /// stations the current leg rides THROUGH, never back at the leg's own start,
  /// which is what stops Kasara -> trunk -> Karjat chaining into a phantom
  /// three-line "one train" at Kalyan.
  List<List<_Leg>> _rideOut(
    List<_Leg> route,
    Set<String> seen,
    bool allowLowFrequency, [
    Set<String> bannedLineIds = const {},
  ]) {
    final reached = <List<_Leg>>[];
    final pending = <List<_Leg>>[route];

    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      final leg = current.last;

      for (final stopId in linesById[leg.lineId]!.stationIds) {
        if (stopId == leg.fromId) continue;
        final extended = [
          ...current.sublist(0, current.length - 1),
          leg.copyWith(toId: stopId),
        ];
        reached.add(extended);

        // The train carries on across a declared through junction.
        for (final lineId in _linesThrough(
          stopId,
          allowLowFrequency,
          bannedLineIds,
        )) {
          if (lineId == leg.lineId) continue;
          if (!_runsThrough(lineId, leg.lineId)) continue;
          if (!seen.add('$stopId@$lineId')) continue;
          pending.add([
            ...extended,
            _Leg(lineId: lineId, fromId: stopId, toId: stopId),
          ]);
        }
      }
    }

    return reached;
  }

  Journey _buildJourney(
    List<_Leg> legs,
    String originId,
    String destinationId,
    String requestedDestinationId,
  ) {
    // Flatten the legs into one chain. A leg normally starts at the station the
    // previous one ended on, so drop the shared station; after a walk
    // interchange it starts at the partner station instead, and BOTH stations
    // belong on the chain (the rider passes through each on foot).
    final chainIds = <String>[];
    for (final leg in legs) {
      final ids = _segmentIds(leg.lineId, leg.fromId, leg.toId);
      if (chainIds.isEmpty || chainIds.last != ids.first) {
        chainIds.addAll(ids);
      } else {
        chainIds.addAll(ids.skip(1));
      }
    }

    // An interchange is where one leg hands over to the next AND that means
    // getting off a train. Crossing a declared through junction (Kasara onto
    // the trunk at Kalyan) is a leg boundary but not a change: the train runs
    // through and the rider stays put. Announcing "get off at Kalyan" there would
    // put them on a platform for no reason.
    final interchanges = <Interchange>[];
    for (var i = 1; i < legs.length; i++) {
      // A walk interchange starts the new leg at a DIFFERENT station than the
      // old leg ended on; the rider alights at the old one and crosses the foot
      // overbridge. A same-station leg boundary on a through service is no
      // change at all.
      final walked = legs[i].fromId != legs[i - 1].toId;
      if (!walked && _runsThrough(legs[i].lineId, legs[i - 1].lineId)) {
        continue;
      }
      final onto = linesById[legs[i].lineId]!;
      final from = linesById[legs[i - 1].lineId]!;
      // Qualify a same-named walk target with the line being boarded.
      //
      // NOT LIVE AGAINST TODAY'S DATA, and the comment here used to say the
      // opposite. Both halves of the Dadar complex WERE named plain "Dadar",
      // which is what this branch was written for; `554063f` renamed them to
      // Dadar Central and Dadar Western on 25 Aug 2026, and Parel/Prabhadevi
      // never shared a name, so no walk pair takes this path now.
      //
      // KEPT ANYWAY, because the names are not ours to promise: the station
      // JSON is GENERATED by tool/build_stations.py out of OSM, and a
      // regenerated pair that shares a name again would otherwise announce
      // "walk across to Dadar" while standing at Dadar. The names are pinned
      // by journey_planner_test's "THE TWO HALVES NO LONGER SHARE A NAME".
      //
      // The qualifier is the LINE's short name, which exists in English only,
      // so a Hindi or Marathi ride says "दादर Western". That is the same
      // English-line-name compromise SpokenCopy documents, and it is how a
      // Mumbai rider says it anyway.
      SpokenName? walkTo;
      if (walked) {
        final alight = stationsById[legs[i - 1].toId]!;
        final board = stationsById[legs[i].fromId]!;
        walkTo = board.name == alight.name
            ? SpokenName(
                en: '${board.name} ${onto.shortName}',
                hi: '${board.nameHi} ${onto.shortName}',
                mr: '${board.nameMr} ${onto.shortName}',
              )
            : board.spokenName;
      }
      interchanges.add(
        Interchange(
          stationId: legs[i - 1].toId,
          fromLineId: from.id,
          toLineId: onto.id,
          toLineShortName: onto.shortName,
          towardsStationName:
              stationsById[_directionTerminalId(legs[i])]!.spokenName,
          isSameNamedService: !walked && onto.shortName == from.shortName,
          walkToStationName: walkTo,
          walkCrossing: walked
              ? _crossingFor(legs[i - 1].toId, legs[i].fromId)
              : null,
          // Keyed by direction as well as station: at Dadar the Western
          // line is platform 1 or 3 going north and 2 or 4 going south, and
          // the terminal is the same one the sentence already says "towards".
          platform: onto.platformAt(
            legs[i].fromId,
            towardsStationId: _directionTerminalId(legs[i]),
          ),
        ),
      );
    }

    return Journey(
      chain: [for (final id in chainIds) stationsById[id]!],
      originStationId: originId,
      destinationStationId: destinationId,
      requestedDestinationId: requestedDestinationId,
      // Resolved HERE because the walk-on station is off the chain, so the
      // Journey itself cannot look it up. Null on the ordinary ride, and the
      // null is what every surface downstream tests.
      walkOnStationName: requestedDestinationId == destinationId
          ? null
          : stationsById[requestedDestinationId]?.spokenName,
      overshootStations: [
        for (final id in _overshootPins(
          legs.last,
          destinationId,
          chainIds.toSet(),
        ))
          stationsById[id]!,
      ],
      wrongWayStations: [
        for (final id in _wrongWayPins(legs.first, originId, chainIds.toSet()))
          stationsById[id]!,
      ],
      interchanges: interchanges,
    );
  }

  /// The safety-net pins one station past the destination.
  ///
  /// Ordinarily the next station along the final leg's own line. At the END of
  /// that line the train does not stop existing: through services run it onto a
  /// branch, so every branch declared as through-running from here gets its own
  /// pin. Which one the train actually takes is unknowable from the plan (a
  /// Kalyan train continues to Kasara or to Karjat, or terminates), so the net
  /// covers all of them rather than guessing one.
  ///
  /// Only DECLARED through services count, never same-name inference: that was
  /// the v1 rule the 12 Jul audit killed.
  List<String> _overshootPins(
    _Leg finalLeg,
    String destinationId,
    Set<String> alreadyInChain,
  ) {
    final onOwnLine = _stationPast(finalLeg, destinationId);
    if (onOwnLine != null) return [onOwnLine];

    final pins = <String>[];
    for (final pair in throughServices) {
      if (!pair.contains(finalLeg.lineId)) continue;
      final ontoId = pair.first == finalLeg.lineId ? pair.last : pair.first;
      final ids = linesById[ontoId]?.stationIds;
      if (ids == null) continue;
      final at = ids.indexOf(destinationId);
      // The destination has to be an END of the onward line for the train to
      // run through it; the pin is that line's next station inward.
      final String? pin;
      if (at == 0) {
        pin = ids.length > 1 ? ids[1] : null;
      } else if (at == ids.length - 1) {
        pin = ids.length > 1 ? ids[ids.length - 2] : null;
      } else {
        pin = null;
      }
      // A pin the ride already passed would send the rider backwards.
      if (pin != null && !alreadyInChain.contains(pin) && !pins.contains(pin)) {
        pins.add(pin);
      }
    }
    return pins;
  }

  /// The pins one station BEHIND the origin, for WRONG_DIRECTION.
  ///
  /// Mirrors [_overshootPins] exactly, stepping the other way: ordinarily the
  /// previous station on the first leg's own line, and at a TERMINUS origin one
  /// per branch that runs back out of it. A rider at Kalyan bound for Dadar who
  /// takes the wrong platform is on a Kasara train or a Karjat train, and the
  /// plan cannot know which, so both are pinned.
  ///
  /// Returns nothing when the origin has no station behind it (CSMT, Churchgate:
  /// every train leaves the same way, so there is no wrong direction to catch),
  /// and nothing when the station behind is one the ride passes anyway, which
  /// would pin a station the rider is meant to reach.
  List<String> _wrongWayPins(
    _Leg firstLeg,
    String originId,
    Set<String> alreadyInChain,
  ) {
    final onOwnLine = _stationBehind(firstLeg, originId);
    if (onOwnLine != null) {
      return alreadyInChain.contains(onOwnLine) ? const [] : [onOwnLine];
    }

    final pins = <String>[];
    for (final pair in throughServices) {
      if (!pair.contains(firstLeg.lineId)) continue;
      final ontoId = pair.first == firstLeg.lineId ? pair.last : pair.first;
      final ids = linesById[ontoId]?.stationIds;
      if (ids == null) continue;
      final at = ids.indexOf(originId);
      // The origin has to be an END of the branch for a train to run back out
      // along it; the pin is that branch's next station outward.
      final String? pin;
      if (at == 0) {
        pin = ids.length > 1 ? ids[1] : null;
      } else if (at == ids.length - 1) {
        pin = ids.length > 1 ? ids[ids.length - 2] : null;
      } else {
        pin = null;
      }
      if (pin != null && !alreadyInChain.contains(pin) && !pins.contains(pin)) {
        pins.add(pin);
      }
    }
    return pins;
  }

  /// The station before [originId] on the first leg's line, against the
  /// direction of travel. Null at the end of the line, and null for a
  /// degenerate single-station leg, which has no direction to be against.
  String? _stationBehind(_Leg firstLeg, String originId) {
    final ids = linesById[firstLeg.lineId]!.stationIds;
    final from = ids.indexOf(firstLeg.fromId);
    final to = ids.indexOf(firstLeg.toId);
    if (from == to) return null;
    final step = to > from ? 1 : -1;
    final behind = ids.indexOf(originId) - step;
    return behind >= 0 && behind < ids.length ? ids[behind] : null;
  }

  /// The station the onward leg's line ends at in its direction of travel, e.g.
  /// Karjat for a leg riding the Karjat branch away from Kalyan. This is how a
  /// train change is described when the line name alone cannot disambiguate it
  /// ("change to Central" while already on Central says nothing; "board the
  /// train towards Karjat" does).
  /// The crossing line for a walk pair, whichever way round the rider takes it.
  /// The data is keyed in [walkInterchanges] order and a journey can use the
  /// pair in either direction, so both keys are tried. The line itself is the
  /// same rails either way; only which side means "arrived" flips, and
  /// [RideProgress] derives that from the station nodes.
  List<(double, double)>? _crossingFor(String nearId, String farId) =>
      walkCrossings['$nearId|$farId'] ?? walkCrossings['$farId|$nearId'];

  /// The end of the line a train from [fromId] to [toId] runs towards, or null
  /// when no one line has both. This is the name on the train.
  ///
  /// [lineId] is the line being ridden, and it goes first. Two stations do not
  /// name a train where lines share track: CSMT to Masjid is a Kalyan train
  /// and a Panvel one, and a Harbour rider's call for help said Kalyan.
  Station? towards(String fromId, String toId, {String? lineId}) {
    for (final line in [?linesById[lineId], ...linesById.values]) {
      final ids = line.stationIds;
      final from = ids.indexOf(fromId);
      final to = ids.indexOf(toId);
      if (from < 0 || to < 0 || from == to) continue;
      return stationsById[to > from ? ids.last : ids.first];
    }
    return null;
  }

  String _directionTerminalId(_Leg leg) {
    final ids = linesById[leg.lineId]!.stationIds;
    final from = ids.indexOf(leg.fromId);
    final to = ids.indexOf(leg.toId);
    return to >= from ? ids.last : ids.first;
  }

  /// The next station after [destinationId] on the final leg's line, continuing in
  /// the direction of travel. Null at the end of the line.
  String? _stationPast(_Leg finalLeg, String destinationId) {
    final ids = linesById[finalLeg.lineId]!.stationIds;
    final from = ids.indexOf(finalLeg.fromId);
    final to = ids.indexOf(destinationId);
    final step = to >= from ? 1 : -1;
    final past = to + step;
    return past >= 0 && past < ids.length ? ids[past] : null;
  }

  /// Station ids on [lineId] from [fromId] to [toId] inclusive, in travel order.
  /// A line is stored in one direction; riding it the other way is the reverse.
  List<String> _segmentIds(String lineId, String fromId, String toId) {
    final ids = linesById[lineId]!.stationIds;
    final from = ids.indexOf(fromId);
    final to = ids.indexOf(toId);
    return from <= to
        ? ids.sublist(from, to + 1)
        : ids.sublist(to, from + 1).reversed.toList();
  }

  int _stationsTravelled(List<_Leg> legs) => legs.fold(
    0,
    (total, leg) =>
        total + _segmentIds(leg.lineId, leg.fromId, leg.toId).length,
  );

  Iterable<String> _linesThrough(
    String stationId,
    bool allowLowFrequency, [
    Set<String> bannedLineIds = const {},
  ]) => linesById.values
      .where(
        (line) =>
            (allowLowFrequency || !line.lowFrequency) &&
            !bannedLineIds.contains(line.id) &&
            line.stationIds.contains(stationId),
      )
      .map((line) => line.id);
}

/// A continuous ride on one line, from boarding it to leaving it.
class _Leg {
  const _Leg({required this.lineId, required this.fromId, required this.toId});

  final String lineId;
  final String fromId;
  final String toId;

  _Leg copyWith({String? toId}) =>
      _Leg(lineId: lineId, fromId: fromId, toId: toId ?? this.toId);
}
