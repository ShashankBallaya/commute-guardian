import '../models/journey.dart';
import '../models/line.dart';

/// One stretch of a ride on one line, as positions in the ride's own station
/// list. [end] is included, and is where the rider changes or gets off.
class RouteLeg {
  const RouteLeg({
    required this.lineId,
    required this.start,
    required this.end,
  });

  final String lineId;
  final int start;
  final int end;
}

/// Which line each part of a ride runs on, so the ride can be drawn in the
/// lines' colours.
///
/// READ OFF THE STATIONS, not off the planner, because a ride restored after
/// the OS killed the app has its stations and nothing else. For each stretch
/// the line that covers the most stations ahead wins, which is the fewest
/// colour changes and matches what the rider does: stay on until you must get
/// off. A walk between two stations is on no line and belongs to no leg.
List<RouteLeg> routeLegs(List<String> chainIds, Map<String, Line> linesById) {
  final legs = <RouteLeg>[];
  var at = 0;
  while (at < chainIds.length - 1) {
    String? best;
    var reach = at;
    for (final line in linesById.values) {
      var here = line.stationIds.indexOf(chainIds[at]);
      if (here < 0) continue;
      var end = at;
      int? step;
      while (end + 1 < chainIds.length) {
        final next = line.stationIds.indexOf(chainIds[end + 1]);
        if (next < 0 || (next - here).abs() != 1) break;
        // One direction per leg: a line cannot double back on itself.
        if (step != null && next - here != step) break;
        step = next - here;
        here = next;
        end++;
      }
      if (end > reach) {
        reach = end;
        best = line.id;
      }
    }
    if (best == null) {
      at++; // a walk
      continue;
    }
    legs.add(RouteLeg(lineId: best, start: at, end: reach));
    at = reach;
  }
  return legs;
}

/// The legs of a PLANNED ride. The plan knows where the rider changes, and it
/// is not always where the lines happen to part: the Trans Harbour and Harbour
/// lines share stations, and a Kasara train runs straight through Kalyan.
List<RouteLeg> journeyLegs(Journey journey, Map<String, Line> linesById) {
  final ids = [for (final station in journey.chain) station.id];
  if (journey.interchanges.isEmpty) return routeLegs(ids, linesById);
  final legs = <RouteLeg>[];
  var start = 0;
  for (final change in journey.interchanges) {
    final end = ids.indexOf(change.stationId, start);
    if (end < 0) return routeLegs(ids, linesById);
    legs.add(RouteLeg(lineId: change.fromLineId, start: start, end: end));
    // Across a bridge the next train leaves from the next station.
    start = change.walkToStationName == null ? end : end + 1;
  }
  return legs..add(
    RouteLeg(
      lineId: journey.interchanges.last.toLineId,
      start: start,
      end: ids.length - 1,
    ),
  );
}

/// One station of a ride, with the line it is drawn on.
class RouteStop {
  const RouteStop(this.name, {this.lineId, this.isChange = false});

  final String name;

  /// The line the rider LEAVES this station on, or arrives on when no
  /// train leaves from here (the last stop, or a walk across a bridge).
  final String? lineId;

  /// The rider changes trains here.
  final bool isChange;
}

/// The stations of [journey] in travel order, coloured and with the changes
/// marked.
List<RouteStop> routeStops(Journey journey, Map<String, Line> linesById) {
  final legs = journeyLegs(journey, linesById);
  final changes = {for (final c in journey.interchanges) c.stationId};
  return [
    for (final (i, station) in journey.chain.indexed)
      RouteStop(
        station.name,
        // At a bridge the train ends here and the rider walks, so the station
        // keeps the colour of the train that brought them.
        lineId:
            legs
                .where((leg) => leg.start <= i && i < leg.end)
                .firstOrNull
                ?.lineId ??
            legs
                .where((leg) => leg.start <= i && i <= leg.end)
                .lastOrNull
                ?.lineId,
        isChange: changes.contains(station.id),
      ),
  ];
}
