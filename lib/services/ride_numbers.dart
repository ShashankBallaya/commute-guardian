import 'dart:math' as math;

import '../models/station.dart';
import 'arrival_estimate.dart';

/// Numbers that the ride screen and the map both show, worked out once so that
/// they cannot disagree.

double _kmFromStation(List<Station> chain, int index) {
  var metres = 0.0;
  for (var i = math.max(index, 0); i < chain.length - 1; i++) {
    metres += chain[i].distanceM(chain[i + 1].lat, chain[i + 1].lng);
  }
  return metres / 1000;
}

/// Along the line to the rider's stop.
///
/// Counted down between stations when the service knows where the train is.
/// Kept within the leg under way, because that value and the station reached
/// arrive in separate messages.
double kmToStop(List<Station> chain, int reachedIndex, RideTimes times) {
  final most = _kmFromStation(chain, reachedIndex);
  return (times.kmLeft ?? most).clamp(
    _kmFromStation(chain, reachedIndex + 1),
    most,
  );
}

/// From the clock times for the moment between a station and the first
/// estimate after it, so the number does not blink out.
int? minutesToNext(int reachedIndex, RideTiming timing, RideTimes times) {
  if (timing.nextMinutes case final minutes?) return minutes;
  final at = times.at(reachedIndex + 1);
  if (at == null) return null;
  return math.max(1, (at.difference(DateTime.now()).inSeconds / 60).round());
}

/// Where the alarm starts: the station before each place the rider has to get
/// off, which is where WakeEscalation arms. Only those still ahead, and none
/// for a ride too short to have such a station: the alarm then starts on the
/// approach.
Set<int> wakeStations(
  List<Station> chain,
  Set<String> changes,
  int reachedIndex,
) => {
  for (var target = 2; target < chain.length; target++)
    if (target - 1 > reachedIndex &&
        (target == chain.length - 1 || changes.contains(chain[target].id)))
      target - 1,
};

/// The train's place on the chain: 2.5 is half way from the third station to
/// the fourth.
double placeOnChain(
  List<Station> chain,
  int reachedIndex,
  RideTimes times, {
  required bool atStation,
}) {
  final reached = reachedIndex.clamp(0, math.max<int>(chain.length - 1, 0));
  if (atStation || reachedIndex < 0 || reached >= chain.length - 1) {
    return reached.toDouble();
  }
  final from = _kmFromStation(chain, reached);
  final leg = from - _kmFromStation(chain, reached + 1);
  final left = times.kmLeft;
  if (left == null || leg <= 0) return reached.toDouble();
  return reached + ((from - left) / leg).clamp(0.0, 1.0);
}
