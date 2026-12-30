import 'dart:io';
import 'dart:math' as math;

import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/models/journey.dart';
import 'package:commute_guardian/models/station.dart';
import 'package:commute_guardian/services/ride_progress.dart';
import 'package:commute_guardian/services/wake_escalation.dart';
import 'package:commute_guardian/services/wind_down.dart';
import 'package:flutter_test/flutter_test.dart';

/// EVERY STATION OF EVERY LINE, BOTH WAYS, on the desk.
///
/// A simulated train calls at each station: straight rails between stops, a
/// fix every few seconds, a halt at every platform. It goes through the same
/// engines, built by the same factories, in the same order as the service.
///
/// WHAT IT CANNOT SAY: anything about a real GPS, a real curve, an OEM killing
/// the service, or sound. NOR ABOUT A WRONG COORDINATE: the train is driven
/// along the same data it is checked against, so a station moved a kilometre
/// still passes (tried, 29 Dec 2026). `station_data_test` and a real ride hold
/// that one. It proves that the station DATA and the engines agree
/// about every stop, including the ones nobody has ridden.
class _Ride {
  final arrivals = <String>[];
  final overshoots = <String>[];
  Duration? ladderAt;
  Duration? arrivedAt;
  int? reachedWhenLadderBegan;
  bool ended = false;
}

const _dwell = Duration(seconds: 25);

_Ride _run(
  Journey journey, {
  required double speedMps,
  required int everyS,
  required double noiseM,
}) {
  final out = _Ride();
  final progress = RideProgress.forJourney(journey);
  final wake = WakeEscalation.forJourney(journey);
  final windDown = WindDown.forJourney(journey);
  final random = math.Random(7);
  final start = DateTime(2026, 12, 29, 9);
  var now = start;

  void onWake(List<WakeAction> actions) {
    if (out.ladderAt != null) return;
    if (actions.any((a) => a is Speak || a is Tone || a is Vibrate)) {
      out.ladderAt = now.difference(start);
      out.reachedWhenLadderBegan = progress.reachedIndex;
    }
  }

  void onWind(List<WindDownAction> actions) {
    if (actions.any((a) => a is WindDownEnd)) out.ended = true;
  }

  void fix(double lat, double lng, double speed) {
    // Metres to degrees, close enough at this latitude for noise.
    final dLat = (random.nextDouble() * 2 - 1) * noiseM / 111000;
    final dLng = (random.nextDouble() * 2 - 1) * noiseM / 105000;
    final la = lat + dLat, ln = lng + dLng;
    final heard = progress.onFix(lat: la, lng: ln, accuracyM: 20);
    onWake(wake.localize(progress.reachedIndex));
    for (final a in heard) {
      if (a.kind == AnnouncementKind.arrival) out.arrivals.add(a.stationId);
      if (a.kind == AnnouncementKind.overshoot) out.overshoots.add(a.stationId);
      if (a.kind == AnnouncementKind.arrival &&
          a.stationId == journey.destinationStationId) {
        out.arrivedAt ??= now.difference(start);
      }
      onWake(wake.onStationEvent(a, now));
      onWind(windDown.onStationEvent(a, now));
    }
    onWake(
      wake.onFix(lat: la, lng: ln, accuracyM: 20, speedMps: speed, now: now),
    );
    onWind(
      windDown.onFix(
        lat: la,
        lng: ln,
        accuracyM: 20,
        speedMps: speed,
        now: now,
      ),
    );
    now = now.add(Duration(seconds: everyS));
    onWake(wake.onTick(now));
    onWind(windDown.onTick(now));
  }

  final chain = journey.chain;
  for (var i = 0; i < chain.length; i++) {
    for (var s = 0; s < _dwell.inSeconds; s += everyS) {
      fix(chain[i].lat, chain[i].lng, 0);
    }
    if (i + 1 == chain.length) break;
    final Station a = chain[i], b = chain[i + 1];
    final steps = math.max(1, a.distanceM(b.lat, b.lng) ~/ (speedMps * everyS));
    for (var k = 1; k < steps; k++) {
      final t = k / steps;
      fix(a.lat + (b.lat - a.lat) * t, a.lng + (b.lng - a.lng) * t, speedMps);
    }
  }
  return out;
}

/// The ride along THIS line. The planner's own answer can leave it: the Vasai
/// and Diva MEMUs are hourly, so it sends the rider round through Dadar or
/// Thane and offers the line itself as the other choice.
Journey? _along(StationRepository repo, List<String> ids) {
  for (final option in repo.planner.planAlternatives(
    originId: ids.first,
    destinationId: ids.last,
  )) {
    if (option.journey.chain.map((s) => s.id).join('|') == ids.join('|')) {
      return option.journey;
    }
  }
  return null;
}

void main() {
  final repo = StationRepository.parse(
    File(StationRepository.assetPath).readAsStringSync(),
  );

  // A slow local with a fix every 5 s, and a fast one with a fix every 10 s
  // and a position that wanders 40 m.
  const trains = [
    (name: 'slow', speedMps: 12.0, everyS: 5, noiseM: 0.0),
    (name: 'fast', speedMps: 25.0, everyS: 10, noiseM: 40.0),
  ];

  for (final line in repo.linesById.values) {
    for (final ids in [line.stationIds, line.stationIds.reversed.toList()]) {
      final label = '${line.id}: ${ids.first} to ${ids.last}';

      test('$label names every station once, in order', () {
        final journey = _along(repo, ids);
        expect(journey, isNotNull, reason: '$label cannot be planned');
        for (final train in trains) {
          final ride = _run(
            journey!,
            speedMps: train.speedMps,
            everyS: train.everyS,
            noiseM: train.noiseM,
          );
          final expected = [for (final s in journey.chain) s.id];
          expect(
            ride.arrivals.where((id) => id != expected.first),
            expected.skip(1),
            reason: '$label, ${train.name} train',
          );
          expect(ride.overshoots, isEmpty, reason: label);
        }
      });

      test('$label wakes the rider before every stop on it', () {
        final faults = <String>[];
        for (var d = 2; d < ids.length; d++) {
          // Boards up to four stops back: far enough for a whole ladder.
          final journey = _along(repo, ids.sublist(math.max(0, d - 4), d + 1));
          if (journey == null) {
            faults.add('no route along the line to ${ids[d]}');
            continue;
          }
          for (final train in trains) {
            final ride = _run(
              journey,
              speedMps: train.speedMps,
              everyS: train.everyS,
              noiseM: train.noiseM,
            );
            final to = '${train.name} train to ${ids[d]}';
            final ladder = ride.ladderAt, arrived = ride.arrivedAt;
            if (arrived == null) {
              faults.add('$to: arrival never announced');
            } else if (ladder == null) {
              faults.add('$to: the ladder never began');
            } else if (ladder >= arrived) {
              faults.add('$to: ladder at $ladder, arrival at $arrived');
            } else if (ride.reachedWhenLadderBegan! <
                journey.chain.length - 3) {
              faults.add(
                '$to: ladder began at stop ${ride.reachedWhenLadderBegan} '
                'of ${journey.chain.length - 1}',
              );
            }
          }
        }
        expect(faults, isEmpty, reason: faults.join('\n'));
      });
    }
  }

  test('the sweep reaches every station in the data', () {
    final swept = {
      for (final line in repo.linesById.values) ...line.stationIds,
    };
    expect(swept, repo.stationsById.keys.toSet());
  });
}
