import 'dart:io';

import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/services/route_legs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final repo = StationRepository.parse(
    File(StationRepository.assetPath).readAsStringSync(),
  );

  test('every station of every leg is on the line the rider sits on', () {
    for (final (from, to) in [
      ('thane', 'kalyan'),
      ('andheri', 'kalyan'),
      ('kalyan', 'chembur'),
      ('churchgate', 'panvel'),
    ]) {
      final journey = repo.planner.plan(originId: from, destinationId: to);
      final stops = routeStops(journey, repo.linesById);
      expect(stops, hasLength(journey.chain.length), reason: '$from to $to');
      for (final (i, stop) in stops.indexed) {
        expect(stop.name, journey.chain[i].name);
        expect(
          repo.linesById[stop.lineId]!.stationIds,
          contains(journey.chain[i].id),
          reason: '${stop.name} is not on ${stop.lineId}',
        );
      }
      // The changes drawn are the changes the engine wakes the rider for.
      expect(
        stops.where((s) => s.isChange).map((s) => s.name),
        journey.interchanges.map((i) => repo.stationsById[i.stationId]!.name),
      );
    }
  });
}
