import 'dart:io';
import 'dart:math' as math;

import 'package:commute_guardian/models/journey.dart';
import 'package:commute_guardian/models/station.dart';
import 'package:commute_guardian/screens/map_screen.dart';
import 'package:commute_guardian/services/rail_map.dart';
import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/services/ride_service_client.dart';
import 'package:commute_guardian/state/journey_providers.dart';
import 'package:commute_guardian/state/ride_position.dart';
import 'package:commute_guardian/state/ride_providers.dart';
import 'package:commute_guardian/state/ride_speed.dart';
import 'package:commute_guardian/widgets/ride_map.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_ride_service_client.dart';

void main() {
  late StationRepository stations;
  late RailMap map;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    stations = await StationRepository.load();
    map = RailMap.parse(File(RailMap.asset).readAsStringSync());
  });

  group('THE MAP DATA', () {
    test('every two neighbours on every line have a track between them', () {
      final byId = <String, Station>{};
      for (final line in stations.linesById.values) {
        final ids = line.stationIds;
        for (var i = 0; i < ids.length - 1; i++) {
          final pair = stations.planner.plan(
            originId: ids[i],
            destinationId: ids[i + 1],
          );
          for (final s in pair.chain) {
            byId[s.id] = s;
          }
          final a = byId[ids[i]], b = byId[ids[i + 1]];
          if (a == null || b == null) continue;
          for (final (from, to) in [(a, b), (b, a)]) {
            final leg = map.leg(from, to);
            final start = map.place(from.lat, from.lng);
            final end = map.place(to.lat, to.lng);
            // Each station is where the alarm thinks it is, and the line is
            // not a detour over some other track.
            expect(
              (leg.first - start).distance,
              lessThan(0.6),
              reason: from.id,
            );
            expect((leg.last - end).distance, lessThan(0.6), reason: to.id);
            var km = 0.0;
            for (var k = 0; k < leg.length - 1; k++) {
              km += (leg[k + 1] - leg[k]).distance;
            }
            final straight = (end - start).distance;
            expect(km, lessThan(straight * 1.6 + 1.2), reason: '$from $to');
          }
        }
      }
    });
  });

  group('WHERE THE RIDER IS', () {
    late Journey journey;
    late RideTrack track;
    setUp(() {
      journey = stations.planner.plan(
        originId: 'thane',
        destinationId: 'kalyan',
      );
      track = RideTrack(map, journey.chain);
    });

    test('a fix beside the track is drawn on it', () {
      final leg = track.legs[1];
      final on = leg[leg.length ~/ 2];
      final place = track.locate(on + const Offset(0.1, 0.1), 1)!;
      expect(place.leg, 1);
      expect((place.point - on).distance, lessThan(0.15));
      expect(place.done.first, leg.first);
    });

    test('a fix far from this line is not forced onto it', () {
      expect(track.locate(track.stations[1] + const Offset(6, 6), 1), isNull);
    });

    test('the train points along the track, the way the ride goes', () {
      final leg = track.legs[2];
      final out = track.headingAt(track.locate(leg[leg.length ~/ 2], 2)!)!;
      final whole = (leg.last - leg.first).direction;
      expect(math.cos(out - whole), greaterThan(0.7));
      final back = RideTrack(
        map,
        stations.planner.plan(originId: 'kalyan', destinationId: 'thane').chain,
      );
      final at = back.stations.length - 4;
      final home = back.headingAt(back.locate(leg[leg.length ~/ 2], at)!)!;
      expect(math.cos(out - home), lessThan(-0.99), reason: 'the other way');
    });

    test('and at both ends of every leg there is still a direction', () {
      for (final (i, leg) in track.legs.indexed) {
        for (final p in [leg.first, leg.last]) {
          expect(track.headingAt(track.locate(p, i)!), isNotNull);
        }
      }
    });

    test('and never onto a part of the ride that is far ahead', () {
      expect(track.locate(track.stations.last, 0), isNull);
    });
  });

  Future<FakeRideServiceClient> open(
    WidgetTester tester, {
    int reached = 1,
    String from = 'thane',
    String to = 'kalyan',
    RidePosition? Function(RideTrack track)? seen,
    RideSpeed? speed,
    Size size = const Size(411, 823),
    double text = 1,
    bool still = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final journey = stations.planner.plan(originId: from, destinationId: to);
    final service = FakeRideServiceClient(
      running: true,
      originId: from,
      destinationId: to,
      reachedIndex: reached,
    );
    final position = seen?.call(RideTrack(map, journey.chain));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rideServiceClientProvider.overrideWithValue(service),
          stationRepositoryProvider.overrideWith((ref) async => stations),
          railMapProvider.overrideWith((ref) async => map),
          ridePositionProvider.overrideWith((ref) => position),
          if (speed != null)
            rideSpeedProvider.overrideWith(() => _FakeSpeed(speed)),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: still,
              textScaler: TextScaler.linear(text),
            ),
            child: child!,
          ),
          home: MapScreen(journey: journey),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return service;
  }

  RidePosition at(
    Offset p, {
    double accuracy = 8,
    Duration age = Duration.zero,
  }) {
    // The way back from the map's own grid.
    final zero = map.place(0, 0), one = map.place(1, 1);
    return RidePosition(
      lat: (p.dy - zero.dy) / (one.dy - zero.dy),
      lng: (p.dx - zero.dx) / (one.dx - zero.dx),
      accuracyM: accuracy,
      at: DateTime.now().subtract(age),
    );
  }

  RidePosition between(
    RideTrack track, {
    double accuracy = 8,
    Duration age = Duration.zero,
  }) => at(
    track.legs[1][track.legs[1].length ~/ 2],
    accuracy: accuracy,
    age: age,
  );

  RideMap shown(WidgetTester tester) => tester.widget(find.byType(RideMap));

  group('IT SAYS WHEN IT DOES NOT KNOW', () {
    testWidgets('a good fix is here', (tester) async {
      await open(tester, seen: between);
      expect(shown(tester).unsure, isFalse);
    });

    testWidgets('no fix, a rough one and an old one are about here', (
      tester,
    ) async {
      await open(tester);
      expect(shown(tester).unsure, isTrue);
      await tester.pumpWidget(const SizedBox());
      await open(tester, seen: (t) => between(t, accuracy: 900));
      expect(shown(tester).unsure, isTrue);
      await tester.pumpWidget(const SizedBox());
      await open(
        tester,
        seen: (t) => between(t, age: const Duration(minutes: 2)),
      );
      expect(shown(tester).unsure, isTrue);
    });

    testWidgets('NO READING IS NOT A ZERO, and the ride is still on', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('Waiting for a GPS reading'), findsOneWidget);
      expect(find.text('Travel Mode is still on.'), findsOneWidget);
      expect(find.text('Stopped'), findsNothing);
    });

    testWidgets('an old speed is not shown, and the fastest still is', (
      tester,
    ) async {
      await open(
        tester,
        seen: between,
        speed: RideSpeed(
          kmh: 80,
          maxKmh: 107.6,
          at: DateTime.now().subtract(
            RideSpeed.staleAfter + const Duration(seconds: 1),
          ),
        ),
      );
      expect(find.text('80'), findsNothing);
      expect(find.text('108'), findsOneWidget);
    });

    testWidgets('a real zero says stopped', (tester) async {
      await open(
        tester,
        seen: between,
        speed: RideSpeed(kmh: 0, at: DateTime.now()),
      );
      expect(find.text('Stopped'), findsOneWidget);
    });
  });

  group('CLOSER AND BACK', () {
    testWidgets('near you, to the stop, and the whole ride again', (
      tester,
    ) async {
      await open(tester, seen: between);
      expect(find.byKey(const Key('map_to_stop')), findsNothing);

      await tester.tap(find.text('Near you'));
      await tester.pumpAndSettle();
      expect(find.text('Whole ride'), findsOneWidget);
      final toStop = find.byKey(const Key('map_to_stop'));
      expect(toStop, findsOneWidget, reason: 'Kalyan is below the screen');

      await tester.tap(toStop);
      await tester.pumpAndSettle();
      expect(toStop, findsNothing);

      await tester.tap(find.text('Whole ride'));
      await tester.pumpAndSettle();
      expect(find.text('Near you'), findsOneWidget);
    });

    testWidgets('two fingers apart and together', (tester) async {
      await open(tester, seen: between);
      final middle = tester.getCenter(find.byKey(const Key('ride_map')));
      Future<void> pinch(double from, double to) async {
        final a = await tester.startGesture(middle - Offset(from, 0));
        final b = await tester.startGesture(middle + Offset(from, 0));
        for (var i = 1; i <= 8; i++) {
          final x = from + (to - from) * i / 8;
          await a.moveTo(middle - Offset(x, 0));
          await b.moveTo(middle + Offset(x, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await a.up();
        await b.up();
        await tester.pumpAndSettle();
      }

      await pinch(30, 140);
      expect(find.text('Whole ride'), findsOneWidget);
      await pinch(140, 12);
      expect(
        find.text('Near you'),
        findsOneWidget,
        reason: 'smaller than the ride comes back to the ride',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a press during the movement turns it round', (tester) async {
      await open(tester, seen: between, still: false);
      await tester.tap(find.byKey(const Key('map_zoom')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Whole ride'));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Near you'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('THE COMPASS', () {
    final compass = find.byKey(const Key('map_compass'));
    String says(WidgetTester tester) => tester
        .widgetList<Semantics>(
          find.ancestor(of: compass, matching: find.byType(Semantics)),
        )
        .map((s) => s.properties.label)
        .whereType<String>()
        .firstWhere((s) => s.startsWith('Compass'));

    testWidgets('north up, then the way the train goes, then north again', (
      tester,
    ) async {
      await open(tester, seen: between, still: false);
      expect(tester.getSize(compass).shortestSide, greaterThanOrEqualTo(48));
      Future<void> settle() async {
        for (var i = 0; i < 14; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      expect(says(tester), contains('north up'));
      await tester.tap(compass);
      await settle();
      expect(find.text('Near you'), findsOneWidget, reason: 'still all of it');
      expect(says(tester), contains('the way the train goes'));
      await tester.tap(compass);
      await settle();
      expect(find.text('Whole ride'), findsOneWidget, reason: 'close now');
      expect(says(tester), contains('north up'));
      await tester.tap(compass);
      await settle();
      expect(find.text('Whole ride'), findsOneWidget, reason: 'stays close');
      expect(tester.takeException(), isNull);
    });

    testWidgets('with no place on the line it goes back to the ride', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(compass);
      await tester.pumpAndSettle();
      expect(says(tester), contains('back to your ride'));
      await tester.tap(compass);
      await tester.pumpAndSettle();
      expect(find.text('Near you'), findsOneWidget);
      expect(says(tester), contains('north up'));
    });
  });

  testWidgets('a ride that ends under the map keeps the map', (tester) async {
    final service = await open(tester, seen: between);
    service.running = false;
    service.emit(const RideEndedByService());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.byType(RideMap), findsOneWidget);
  });

  for (final (from, to) in [
    ('dadar', 'matunga'),
    ('dahanu_road', 'churchgate'),
    ('ghansoli', 'dadar'),
    ('kalyan', 'csmt'),
  ]) {
    testWidgets('$from to $to fits every phone and text size', (tester) async {
      for (final size in const [
        Size(320, 568),
        Size(360, 640),
        Size(411, 914),
        Size(800, 1100),
      ]) {
        for (final text in const [1.0, 2.0]) {
          for (final reached in const [-1, 0, 99]) {
            await tester.pumpWidget(const SizedBox());
            await open(
              tester,
              from: from,
              to: to,
              reached: reached,
              size: size,
              text: text,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '$size text $text reached $reached',
            );
            expect(
              tester.getSize(find.byKey(const Key('map_back'))).height,
              greaterThanOrEqualTo(48),
            );
          }
        }
      }
    });
  }
}

class _FakeSpeed extends RideSpeedNotifier {
  _FakeSpeed(this._value);
  final RideSpeed _value;
  @override
  RideSpeed build() => _value;
}
