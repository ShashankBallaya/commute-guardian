import 'dart:io';

import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/models/station.dart';
import 'package:commute_guardian/services/arrival_estimate.dart';
import 'package:commute_guardian/services/ride_service_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final repo = StationRepository.parse(
    File(StationRepository.assetPath).readAsStringSync(),
  );
  final legs = ArrivalEstimate.parse(
    File(ArrivalEstimate.assetPath).readAsStringSync(),
  );
  final start = DateTime(2026, 12, 30, 9);

  ArrivalEstimate ride(String from, String to) {
    final journey = repo.planner.planAlong(
      originId: from,
      destinationId: to,
      routeChainIds: null,
    );
    return ArrivalEstimate(
      chain: journey.chain,
      legMinutes: legs,
      changes: {for (final i in journey.interchanges) i.stationId},
    );
  }

  ArrivalRange? at(
    ArrivalEstimate estimate,
    int reached, {
    double part = 0.5,
    bool atStation = false,
    double accuracyM = 10,
    DateTime? now,
  }) {
    final a = estimate.chain[reached];
    final b = estimate.chain[(reached + 1).clamp(0, estimate.chain.length - 1)];
    final t = atStation ? 0.0 : part;
    return estimate.onFix(
      lat: a.lat + (b.lat - a.lat) * t,
      lng: a.lng + (b.lng - a.lng) * t,
      accuracyM: accuracyM,
      at: now ?? start,
      reachedIndex: reached,
      atStation: atStation,
    );
  }

  test('it counts down as the train moves, and is always a range', () {
    final estimate = ride('dadar', 'kalyan');
    final last = estimate.chain.length - 1;
    var before = 99;
    var shown = 0;
    for (var i = 1; i < last; i++) {
      for (final part in [0.2, 0.8]) {
        final range = at(
          estimate,
          i,
          part: part,
          now: start.add(
            Duration(minutes: 3 * i, seconds: (part * 60).round()),
          ),
        );
        if (range == null) continue;
        shown++;
        expect(range.from, lessThan(range.to));
        expect(range.from, greaterThan(0));
        expect(range.to, lessThanOrEqualTo(before));
        before = range.to;
      }
    }
    expect(shown, greaterThan(4));
    expect(before, lessThan(6));
  });

  test('it says nothing while the stop is far away', () {
    expect(at(ride('csmt', 'kalyan'), 2), isNull);
  });

  test('it says nothing on the platform before the train leaves', () {
    final estimate = ride('thakurli', 'kalyan');
    expect(at(estimate, 0, atStation: true), isNull);
  });

  test('a held train loses its number, and gets it back when it moves', () {
    final estimate = ride('dadar', 'thane');
    final i = estimate.chain.length - 3;
    expect(at(estimate, i), isNotNull);
    expect(
      at(estimate, i, now: start.add(const Duration(minutes: 1))),
      isNotNull,
    );
    expect(at(estimate, i, now: start.add(const Duration(minutes: 3))), isNull);
    expect(
      at(estimate, i, part: 0.8, now: start.add(const Duration(minutes: 4))),
      isNotNull,
    );
  });

  test('a fix that could be anywhere is not used', () {
    final estimate = ride('dadar', 'thane');
    expect(at(estimate, estimate.chain.length - 3, accuracyM: 900), isNull);
  });

  test('with a change of trains ahead it waits until that is over', () {
    final estimate = ride('ghatkopar', 'chembur');
    final change = estimate.chain.indexWhere(
      (s) => estimate.changes.contains(s.id),
    );
    expect(change, greaterThan(0));
    expect(at(estimate, change - 1), isNull);
    expect(at(estimate, change, atStation: true), isNull);
    expect(at(estimate, change), isNotNull);
  });

  test('a leg with no timetable gives no estimate, never a guess', () {
    final estimate = ride('nerul', 'uran');
    expect(at(estimate, estimate.chain.length - 2), isNull);
  });

  test('every leg in the table is a real one with believable minutes', () {
    final pairs = {
      for (final line in repo.linesById.values)
        for (var i = 1; i < line.stationIds.length; i++) ...[
          '${line.stationIds[i - 1]}>${line.stationIds[i]}',
          '${line.stationIds[i]}>${line.stationIds[i - 1]}',
        ],
    };
    for (final MapEntry(:key, :value) in legs.entries) {
      expect(pairs, contains(key));
      final ids = key.split('>');
      final Station a = repo.station(ids[0]);
      final Station b = repo.station(ids[1]);
      final kmh = a.distanceM(b.lat, b.lng) / 1000 / (value / 60);
      expect(kmh, inInclusiveRange(8, 80), reason: '$key $value min');
    }
    for (final id in ['csmt>masjid', 'dadar>matunga', 'virar>nallasopara']) {
      expect(legs, contains(id));
    }
  });

  test('it crosses to the screens, and so does "nothing to say"', () {
    ArrivalEstimated read(Object data) =>
        parseServiceData(data).whereType<ArrivalEstimated>().single;
    expect(
      read({
        'arrival': [8, 13],
      }).range,
      (from: 8, to: 13),
    );
    expect(read({'arrival': <int>[]}).range, isNull);
    expect(arrivalWords((from: 8, to: 13)), 'about 8 to 13 min');
  });
}
