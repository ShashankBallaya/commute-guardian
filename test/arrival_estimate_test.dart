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

  RideTiming timing(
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

  ArrivalRange? at(
    ArrivalEstimate estimate,
    int reached, {
    double part = 0.5,
    bool atStation = false,
    double accuracyM = 10,
    DateTime? now,
  }) => timing(
    estimate,
    reached,
    part: part,
    atStation: atStation,
    accuracyM: accuracyM,
    now: now,
  ).arrival;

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

  test('A HELD TRAIN SAYS SO, and stops when it moves', () {
    final estimate = ride('dadar', 'thane');
    final i = estimate.chain.length - 3;
    DateTime after(int minutes) => start.add(Duration(minutes: minutes));
    expect(timing(estimate, i).held, isFalse);
    expect(timing(estimate, i, now: after(1)).held, isFalse);

    final standing = timing(estimate, i, now: after(3));
    expect(standing.held, isTrue);
    expect(standing.nextMinutes, isNull, reason: 'nobody knows when it moves');
    expect(timingWords(standing), matches(r'^Held up, then \d+ to \d+ min$'));

    final moving = timing(estimate, i, part: 0.8, now: after(4));
    expect(moving.held, isFalse);
    expect(moving.nextMinutes, isNotNull);
    expect(timingWords(moving), startsWith('about '));
  });

  test('held far from the stop is still said, with no number', () {
    final estimate = ride('csmt', 'kalyan');
    timing(estimate, 3);
    final standing = timing(
      estimate,
      3,
      now: start.add(const Duration(minutes: 3)),
    );
    expect(timingWords(standing), 'Held up');
  });

  test('WAITING ON A PLATFORM FOR A TRAIN IS NOT A HELD TRAIN', () {
    final change = ride('ghatkopar', 'chembur');
    final at = change.chain.indexWhere((s) => change.changes.contains(s.id));
    for (final (estimate, i) in [
      (ride('thakurli', 'kalyan'), 0),
      (change, at),
    ]) {
      timing(estimate, i, atStation: true);
      expect(
        timing(
          estimate,
          i,
          atStation: true,
          now: start.add(const Duration(minutes: 20)),
        ),
        noTiming,
      );
    }
  });

  test('the next station has a time even when the stop is too far away', () {
    final estimate = ride('csmt', 'kalyan');
    final early = timing(estimate, 3, part: 0.1);
    final late = timing(estimate, 3, part: 0.9);
    expect(early.arrival, isNull);
    expect(early.nextMinutes, greaterThanOrEqualTo(late.nextMinutes!));
    expect(late.nextMinutes, 1);
    expect(timingWords(early), isNull);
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
        'nextMinutes': 3,
        'held': true,
      }).timing,
      (arrival: (from: 8, to: 13), nextMinutes: 3, held: true),
    );
    expect(read({'arrival': <int>[]}).timing, noTiming);
    expect(arrivalWords((from: 8, to: 13)), 'about 8 to 13 min');
  });
}
