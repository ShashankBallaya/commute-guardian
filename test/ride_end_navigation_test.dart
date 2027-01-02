import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:commute_guardian/data/app_database.dart';
import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/main.dart';
import 'package:commute_guardian/screens/map_screen.dart';
import 'package:commute_guardian/screens/arrival_screen.dart';
import 'package:commute_guardian/screens/home_screen.dart';
import 'package:commute_guardian/screens/travel_mode_screen.dart';
import 'package:commute_guardian/services/ride_service_client.dart';
import 'package:commute_guardian/state/journey_providers.dart';
import 'package:commute_guardian/state/ride_providers.dart';

import 'support/fake_ride_service_client.dart';

/// THE PRODUCT STACK, which no widget test had ever assembled.
///
/// Every earlier end-of-ride test mounted the DEBUG screen as the host, and the
/// debug screen sets `resumesTravelModeScreen = false`, so **Screen 4 was never
/// on the navigator** when Screen 5 closed. The product stack is
/// Home -> Screen 4 -> Screen 5, and that third layer is where the bug lives.
///
/// Reported from a real ride on 13 Aug 2026, Shahad to Dombivli: the owner
/// pressed End journey on Screen 5, landed back on **Screen 4**, and had to
/// press End journey a second time. `ride_orchestration.dart` carried a comment
/// asserting the opposite ("Screen 5 over Screen 4 lands on Screen 1 either
/// way"), reasoned rather than measured, and it survived four months.
/// Returns the in-memory database, so a test can ask what the ride recorded.
Future<AppDatabase> _pumpProductStack(
  WidgetTester tester,
  FakeRideServiceClient service,
) async {
  final raw = File(StationRepository.assetPath).readAsStringSync();
  final db = AppDatabase.inMemory();
  addTearDown(db.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWith((ref) => db),
        onboardingSeenProvider.overrideWith((ref) async => true),
        stationRepositoryProvider.overrideWith(
          (ref) async => StationRepository.parse(raw),
        ),
        fixAcquirerProvider.overrideWithValue(
          () async => throw StateError('no GPS under test'),
        ),
        rideServiceClientProvider.overrideWithValue(service),
      ],
      child: const CommuteGuardianDebugApp(),
    ),
  );
  await tester.pumpAndSettle();
  return db;
}

void main() {
  // Reduced motion: the rider's dot breathes for as long as it is on screen, so
  // pumpAndSettle would never find a quiet frame.
  setUp(() {
    final dispatcher =
        TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
  });

  testWidgets('a running ride puts Screen 4 on the product stack', (
    tester,
  ) async {
    // The precondition for everything below. If this ever fails, the test
    // beneath it is passing for the wrong reason.
    final service = FakeRideServiceClient(
      running: true,
      originId: 'shahad',
      destinationId: 'dombivli',
    );
    await _pumpProductStack(tester, service);

    expect(find.byType(TravelModeScreen), findsOneWidget);
  });

  // On two phones the Speed screen, now the Map, was one gray sheet, which is how a release
  // build draws a crash (30 and 31 Dec 2026). A ride started away from its
  // first station has reached index -1, and the station was looked up by it.
  for (final reached in [-1, 0, 2]) {
    testWidgets('The map opens with $reached as the last station reached', (
      tester,
    ) async {
      final service = FakeRideServiceClient(
        running: true,
        originId: 'shahad',
        destinationId: 'dombivli',
      )..reachedIndex = reached;
      await _pumpProductStack(tester, service);

      final row = find.byKey(const Key('open_map'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(MapScreen), findsOneWidget);
      expect(find.text('Waiting for a GPS reading'), findsOneWidget);
    });
  }

  testWidgets('ENDING FROM SCREEN 5 LANDS ON HOME, not back on Screen 4', (
    tester,
  ) async {
    final service = FakeRideServiceClient(
      running: true,
      originId: 'shahad',
      destinationId: 'dombivli',
    );
    await _pumpProductStack(tester, service);
    expect(find.byType(TravelModeScreen), findsOneWidget);

    service.emit(const DestinationReached());
    await tester.pumpAndSettle();
    expect(find.byType(ArrivalScreen), findsOneWidget);

    // End now, exactly as the rider pressed it on the Dombivli platform.
    service.running = false;
    await tester.tap(find.text('End now'));
    service.emit(const RideEndedByService());
    await tester.pumpAndSettle();

    expect(find.byType(ArrivalScreen), findsNothing);
    expect(
      find.byType(TravelModeScreen),
      findsNothing,
      reason:
          'the ride is over, so the ride screen must not be what the rider '
          'is left holding. This is the 13 Aug bug: one tap ended the ride '
          'and dropped the rider on Screen 4, needing a second End journey.',
    );
    expect(
      find.byType(HomeScreen),
      findsOneWidget,
      reason: 'a finished ride returns the rider to Home',
    );
  });

  test('END JOURNEY CLOSES FIRST AND STILL TIDIES AFTER', () {
    // Split on 13 Aug 2026: the rider used to watch a battery read (allowed
    // two whole seconds) and a database write before Screen 4 would close.
    // Closing first is only safe if the tidying still happens, and losing it
    // would cost the history row silently, which is the half nobody would
    // notice until they opened History a week later.
    final source = File(
      'lib/screens/ride_orchestration.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');

    final start = source.indexOf('Future<void> endJourney() async {');
    expect(start, greaterThan(-1), reason: 'the End journey handler is gone');
    final body = source.substring(
      start,
      source.indexOf('\n          }\n', start),
    );

    final ends = body.indexOf('endRide()');
    final closes = body.indexOf('removeRoute(route)');
    final tidies = body.indexOf('finishRide()');

    expect(ends, greaterThan(-1), reason: 'the ride must actually be stopped');
    expect(closes, greaterThan(ends), reason: 'stop the ride, then close');
    expect(
      tidies,
      greaterThan(closes),
      reason: 'the history row and battery reading come AFTER the screen goes',
    );
  });

  test('and the service-ended path shares that tidying, so the two cannot '
      'drift apart', () {
    final source = File(
      'lib/screens/ride_orchestration.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final start = source.indexOf('Future<void> onRideEndedByService() async {');
    expect(start, greaterThan(-1));
    final body = source.substring(start, source.indexOf('\n  }', start));

    expect(body, contains('finishRide()'));
    expect(
      body,
      isNot(contains('recordRide()')),
      reason: 'a second copy of the tidying is how one path loses a step',
    );
  });

  testWidgets('A DECLINED RIDE STILL GETS ITS HISTORY ROW', (tester) async {
    // FOUND 17 AUG 2026, one day after the resume shipped. The row is written
    // by recordRide, which hangs off the UI's finishRide path, and a rider who
    // declines the offer on Screen 1 never reaches it. So a journey the OS
    // killed vanished twice: once from the ride, and again from History.
    //
    // The button says "No, I finished this ride". The rider is not telling us
    // the journey never happened.
    final service = FakeRideServiceClient(
      // The kill: a ride in flight with no service running it.
      running: false,
      rideInFlight: true,
      originId: 'shahad',
      destinationId: 'dombivli',
      startedAt: DateTime.now().subtract(const Duration(minutes: 25)),
      startBatteryPct: 88,
    );
    final db = await _pumpProductStack(tester, service);
    expect(find.byKey(const Key('resume_ride_card')), findsOneWidget);

    await tester.tap(find.byKey(const Key('decline_resume_ride')));
    // Settled AND advanced. The row is written after the dismissal, on purpose,
    // and writing it reads the battery behind a two-second timeout that this
    // binding never answers. pumpAndSettle alone stops before that timer fires.
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    final rides = await db.recent();
    expect(rides, hasLength(1), reason: 'the journey the rider took is gone');
    expect(rides.single.originId, 'shahad');
    expect(rides.single.destinationId, 'dombivli');
    expect(
      rides.single.reachedDestination,
      isFalse,
      reason: 'nothing ever announced the destination, and the row must say so',
    );
    // The seed goes with it, so a later teardown cannot write the row twice.
    expect(service.commands, contains('clearRideRecordSeed'));
  });

  testWidgets('THE HISTORY ROW NAMES THE CORRIDOR THE RIDER CHOSE', (
    tester,
  ) async {
    // ADR 0004, the part left undone when the picker shipped: the row stored
    // the station COUNT, and a count is not an identity. Ghansoli to CSMT is
    // three different rides (via Sanpada, via Juinagar, via Thane) and until
    // now History wrote all three down the same way.
    //
    // THE TEST RIDES THE ONE THE PLANNER WOULD NOT HAVE PICKED. via Sanpada is
    // the default at 20 stations; this ride is the 23-station via Thane, which
    // is what the Ghansoli tester told us she actually takes. A row that
    // replanned from the endpoints instead of from the stored corridor would
    // say "via Sanpada", so the assertion cannot pass by accident.
    final repo = StationRepository.parse(
      File(StationRepository.assetPath).readAsStringSync(),
    );
    final viaThane = repo.planner
        .planAlternatives(originId: 'ghansoli', destinationId: 'csmt')
        .firstWhere((option) => option.viaLabel == 'via Thane');

    final service = FakeRideServiceClient(
      running: false,
      rideInFlight: true,
      originId: 'ghansoli',
      destinationId: 'csmt',
      startedAt: DateTime.now().subtract(const Duration(minutes: 55)),
      routeChainIds: viaThane.chainIds,
    );
    final db = await _pumpProductStack(tester, service);

    await tester.tap(find.byKey(const Key('decline_resume_ride')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    final row = (await db.recent()).single;
    expect(row.viaLabel, 'via Thane');
    // And the count comes off the same replan, so the two can never describe
    // different rides.
    expect(row.stationCount, viaThane.chainIds.length);
  });

  testWidgets('A CORRIDOR THAT NO LONGER PLANS IS NOT NAMED IN THE ROW', (
    tester,
  ) async {
    // `planAlong` falls back to the DEFAULT route whenever the stored chain
    // no longer plans, which is right for a resume and would be a lie in a
    // record: the row would read "via Sanpada" for a ride the rider took
    // through Thane. Station data is regenerated from OSM and Dadar has
    // already been split once, so a chain can outlive the network it was
    // planned on.
    //
    // The row is still written, with the default route's count, exactly as it
    // was before this column existed. What it does not do is add a name that
    // could be false.
    final service = FakeRideServiceClient(
      running: false,
      rideInFlight: true,
      originId: 'ghansoli',
      destinationId: 'csmt',
      startedAt: DateTime.now().subtract(const Duration(minutes: 55)),
      // A chain no planner will ever answer with: the stations are real, the
      // route is not.
      routeChainIds: const ['ghansoli', 'karjat', 'csmt'],
    );
    final db = await _pumpProductStack(tester, service);

    await tester.tap(find.byKey(const Key('decline_resume_ride')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    final row = (await db.recent()).single;
    expect(row.destinationId, 'csmt', reason: 'the row is still written');
    expect(
      row.viaLabel,
      isNull,
      reason: 'the default route is via Sanpada, and she did not choose it',
    );
  });

  testWidgets('and declining still takes the offer away', (tester) async {
    // The behaviour the button already had. Writing a row must not cost the
    // rider the dismissal, which is the half they can actually see.
    final service = FakeRideServiceClient(
      running: false,
      rideInFlight: true,
      originId: 'shahad',
      destinationId: 'dombivli',
      startedAt: DateTime.now().subtract(const Duration(minutes: 25)),
    );
    await _pumpProductStack(tester, service);

    await tester.tap(find.byKey(const Key('decline_resume_ride')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('resume_ride_card')), findsNothing);
    // ASSERTED BEFORE THE CLOCK MOVES, and that is the point of doing it here:
    // the offer is gone on the frame after the tap, without waiting for the
    // battery read the history row needs. Advanced afterwards only so the
    // row's timer does not outlive the widget tree.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(service.rideInFlight, isFalse);
    expect(
      service.commands,
      isNot(contains('startRide:shahad->dombivli')),
      reason: 'declining must never start the ride it is declining',
    );
  });
}
