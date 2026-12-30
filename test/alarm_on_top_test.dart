import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:commute_guardian/data/app_database.dart';
import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/main.dart';
import 'package:commute_guardian/screens/arrival_screen.dart';
import 'package:commute_guardian/screens/home_screen.dart';
import 'package:commute_guardian/screens/ride_orchestration.dart';
import 'package:commute_guardian/screens/travel_mode_screen.dart';
import 'package:commute_guardian/screens/wake_alert_screen.dart';
import 'package:commute_guardian/services/ride_service_client.dart';
import 'package:commute_guardian/state/journey_providers.dart';
import 'package:commute_guardian/state/ride_providers.dart';

import 'support/fake_ride_service_client.dart';

/// NOTHING THE APP OPENS BY ITSELF MAY COVER A RINGING ALARM.
///
/// Found by reading, proven at the desk 29 Dec 2026. The destination was
/// reached with the ladder still climbing, Screen 5 opened over the wake alert,
/// and "I'm awake" was gone from the screen while the alarm got louder. When
/// the ladder did stand down, the alert's own `pop()` took Screen 5 instead of
/// itself and left the rider on an alert for an alarm that had stopped.
Future<void> _pump(WidgetTester tester, FakeRideServiceClient service) async {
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
}

FakeRideServiceClient _ride({bool alarm = false, bool reached = false}) =>
    FakeRideServiceClient(
      running: true,
      originId: 'kalyan',
      destinationId: 'thane',
      wakeLadderLive: alarm,
      destinationReached: reached,
    );

final _ack = find.byKey(const Key('wake_ack')).hitTestable();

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

  setUp(RideOrchestration.resetAlertLatches);

  testWidgets('ARRIVING DOES NOT COVER THE ALARM, and the arrival still comes '
      'once it is answered', (tester) async {
    final service = _ride();
    await _pump(tester, service);
    service.emit(const WakeLadderChanged(true, rung: 1));
    await tester.pumpAndSettle();
    expect(_ack, findsOneWidget);

    service.emit(const DestinationReached());
    await tester.pumpAndSettle();
    expect(_ack, findsOneWidget, reason: 'the alarm is still sounding');
    expect(find.byType(ArrivalScreen), findsNothing);

    service.emit(const WakeLadderChanged(false));
    await tester.pumpAndSettle();
    expect(find.byType(WakeAlertScreen), findsNothing);
    expect(find.byType(ArrivalScreen), findsOneWidget);
  });

  testWidgets('an alarm that starts while the arrival is being prepared wins '
      'too', (tester) async {
    // showArrival reads the store and the saved routes before it pushes. Both
    // events land in that gap, so a single check at the top would miss this.
    final service = _ride();
    await _pump(tester, service);
    service
      ..emit(const DestinationReached())
      ..emit(const WakeLadderChanged(true, rung: 1));
    await tester.pumpAndSettle();
    expect(_ack, findsOneWidget);

    service.emit(const WakeLadderChanged(false));
    await tester.pumpAndSettle();
    expect(find.byType(ArrivalScreen), findsOneWidget);
    expect(find.byType(WakeAlertScreen), findsNothing);
  });

  testWidgets('an alarm AFTER the arrival opens over it and leaves it behind', (
    tester,
  ) async {
    final service = _ride();
    await _pump(tester, service);
    service.emit(const DestinationReached());
    await tester.pumpAndSettle();
    service.emit(const WakeLadderChanged(true, rung: 1));
    await tester.pumpAndSettle();
    expect(_ack, findsOneWidget);

    service.emit(const WakeLadderChanged(false));
    await tester.pumpAndSettle();
    expect(find.byType(ArrivalScreen).hitTestable(), findsOneWidget);
  });

  testWidgets('A RIDE THAT ENDS WITH THE ALARM UP LANDS ON HOME, with no late '
      'arrival screen', (tester) async {
    final service = _ride();
    await _pump(tester, service);
    service.emit(const WakeLadderChanged(true, rung: 1));
    await tester.pumpAndSettle();
    service.emit(const DestinationReached());
    await tester.pumpAndSettle();

    service.running = false;
    service.emit(const RideEndedByService());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(ArrivalScreen), findsNothing);
    expect(find.byType(WakeAlertScreen), findsNothing);
    expect(find.byType(TravelModeScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('REOPENING THE APP MID-ALARM SHOWS THE ALARM, not Travel Mode '
      'on top of it', (tester) async {
    final service = _ride(alarm: true);
    await _pump(tester, service);
    expect(_ack, findsOneWidget);

    service.emit(const WakeLadderChanged(false));
    await tester.pumpAndSettle();
    expect(find.byType(WakeAlertScreen), findsNothing);
    expect(
      find.byType(TravelModeScreen).hitTestable(),
      findsOneWidget,
      reason: 'the ride is still running, so the rider goes back to it',
    );
  });

  testWidgets('THE ALERT TAKES ONLY ITSELF AWAY. A second alert event while it '
      'closes must not close the screen beneath', (tester) async {
    final service = _ride();
    await _pump(tester, service);
    service.emit(const WakeLadderChanged(true, rung: 1));
    await tester.pumpAndSettle();

    service.emit(const WakeLadderChanged(false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    service.emit(const WindDownChanged(true));
    await tester.pumpAndSettle();
    expect(find.byType(WakeAlertScreen), findsNothing);
    expect(find.byType(TravelModeScreen).hitTestable(), findsOneWidget);
  });
}
