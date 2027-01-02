import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/station.dart';

/// A shape and where it is, so that what is off the screen is not drawn.
typedef MapShape = ({Path path, Rect bounds});

/// The network's tracks and water, from `tool/build_map.py`. ALL OF IT IS IN
/// THE APP: a ride asks no server for a map, so nobody learns where it goes and
/// it works in a tunnel.
///
/// In kilometres, x to the east and y to the SOUTH, as a screen counts.
class RailMap {
  RailMap._(this._south, this._west, this._kmPerLat, this._kmPerLng);

  factory RailMap.parse(String source) {
    final data = jsonDecode(source) as Map<String, dynamic>;
    final corner = data['corner'] as List;
    final scale = data['kmPerDegree'] as List;
    double number(Object? value) => (value! as num).toDouble();
    final map = RailMap._(
      number(corner[0]),
      number(corner[1]),
      number(scale[0]),
      number(scale[1]),
    );
    (data['legs'] as Map<String, dynamic>).forEach(
      (key, line) => map._legs[key] = _points(line as List),
    );
    for (final line in data['rail'] as List) {
      map.rail.add(_shape([line as List], closed: false));
    }
    map.water.add(_shape([data['sea'] as List], closed: true));
    for (final ring in data['islands'] as List) {
      map.islands.add(_shape([ring as List], closed: true));
    }
    for (final rings in data['water'] as List) {
      map.water.add(_shape((rings as List).cast<List>(), closed: true));
    }
    return map;
  }

  static const asset = 'assets/map/rail_map.json';

  /// Bytes and not `loadString`, which hands a file this big to another
  /// isolate: slower here than the reading itself.
  static Future<RailMap> load() async {
    final bytes = await rootBundle.load(asset);
    return RailMap.parse(utf8.decode(Uint8List.sublistView(bytes)));
  }

  final double _south;
  final double _west;
  final double _kmPerLat;
  final double _kmPerLng;
  final Map<String, List<Offset>> _legs = {};

  final List<MapShape> rail = [];

  /// The sea is the first.
  final List<MapShape> water = [];
  final List<MapShape> islands = [];

  Offset place(double lat, double lng) =>
      Offset((lng - _west) * _kmPerLng, (_south - lat) * _kmPerLat);

  /// The track from one station to the next. Straight where there is none,
  /// which is the walk across a foot bridge.
  List<Offset> leg(Station from, Station to) =>
      _legs['${from.id}|${to.id}'] ??
      _legs['${to.id}|${from.id}']?.reversed.toList() ??
      [place(from.lat, from.lng), place(to.lat, to.lng)];

  static List<Offset> _points(List steps) {
    var x = 0, y = 0;
    return [
      for (var i = 0; i < steps.length; i += 2)
        Offset(
          (x += steps[i] as int) / 1000,
          -(y += steps[i + 1] as int) / 1000,
        ),
    ];
  }

  static MapShape _shape(List<List> rings, {required bool closed}) {
    final path = Path()..fillType = PathFillType.evenOdd;
    for (final ring in rings) {
      path.addPolygon(_points(ring), closed);
    }
    return (path: path, bounds: path.getBounds());
  }
}

final railMapProvider = FutureProvider<RailMap>((ref) => RailMap.load());

/// One ride as a line on the map.
class RideTrack {
  RideTrack(RailMap map, List<Station> chain) {
    for (var i = 0; i < chain.length - 1; i++) {
      legs.add(map.leg(chain[i], chain[i + 1]));
    }
    stations = [
      for (final leg in legs) leg.first,
      if (legs.isNotEmpty) legs.last.last,
    ];
  }

  /// Between each station and the next.
  final List<List<Offset>> legs = [];
  late final List<Offset> stations;

  /// How far off its own line a train may be drawn on it. A fix is often a
  /// hundred metres out, and a dot beside the track looks like a fault.
  static const offLineKm = 0.5;

  /// Which way the train points at a [place], clockwise from the east.
  ///
  /// FROM THE TRACK AND NOT FROM THE PHONE: a GPS bearing is noise below
  /// walking pace, and a train stands at every station. Over 300 m of track,
  /// so the points do not make it shake, and never past the next station,
  /// where the rider may change to a train that leaves the other way.
  double? headingAt(({int leg, Offset point, List<Offset> done}) place) {
    Offset along(Iterable<Offset> way) {
      var at = way.first, left = 0.15;
      for (final next in way.skip(1)) {
        final step = (next - at).distance;
        if (step >= left) return Offset.lerp(at, next, left / step)!;
        left -= step;
        at = next;
      }
      return at;
    }

    final ahead = legs[place.leg].skip(place.done.length - 1);
    final way =
        along([place.point, ...ahead]) - along(place.done.reversed.toList());
    return way.distance < 0.01 ? null : way.direction;
  }

  /// The place on the line nearest to [fix]: which leg, the point, and the leg
  /// as far as that point. Null when the phone is not on this line.
  ///
  /// Only looked for round [reachedIndex], because two parts of one ride can
  /// lie side by side.
  ({int leg, Offset point, List<Offset> done})? locate(
    Offset fix,
    int reachedIndex,
  ) {
    ({int leg, Offset point, List<Offset> done})? best;
    var nearest = offLineKm;
    final from = math.max(0, reachedIndex - 1);
    for (var i = from; i < math.min(legs.length, from + 3); i++) {
      final leg = legs[i];
      for (var j = 0; j < leg.length - 1; j++) {
        final a = leg[j], step = leg[j + 1] - a;
        final t = step.distanceSquared == 0
            ? 0.0
            : (((fix - a).dx * step.dx + (fix - a).dy * step.dy) /
                      step.distanceSquared)
                  .clamp(0.0, 1.0);
        final point = a + step * t;
        final away = (fix - point).distance;
        if (away >= nearest) continue;
        nearest = away;
        best = (leg: i, point: point, done: [...leg.take(j + 1), point]);
      }
    }
    return best;
  }
}
