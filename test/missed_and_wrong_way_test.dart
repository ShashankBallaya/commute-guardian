import 'dart:io';

import 'package:commute_guardian/data/app_database.dart';
import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/main.dart';
import 'package:commute_guardian/models/app_settings.dart';
import 'package:commute_guardian/screens/arrival_screen.dart';
import 'package:commute_guardian/screens/preparing_flow.dart';
import 'package:commute_guardian/screens/ride_orchestration.dart';
import 'package:commute_guardian/screens/travel_mode_screen.dart';
import 'package:commute_guardian/screens/wrong_way_screen.dart';
import 'package:commute_guardian/services/audio_output_gateway.dart';
import 'package:commute_guardian/services/commit_announcer.dart';
import 'package:commute_guardian/services/ride_service_client.dart';
import 'package:commute_guardian/state/journey_providers.dart';
import 'package:commute_guardian/screens/onboarding_screen.dart';
import 'package:commute_guardian/state/ride_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_permissions.dart';
import 'support/fake_ride_service_client.dart';

/// Kalyan to Mulund. The stop after Mulund is Nahur, and one stop the wrong way
/// out of Kalyan is Shahad or Vithalwadi.
void main() {
  final repo = StationRepository.parse(
    File(StationRepository.assetPath).readAsStringSync(),
  );

  setUp(() {
    RideOrchestration.resetAlertLatches();
    final dispatcher =
        TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
  });

  Future<FakeRideServiceClient> pump(
    WidgetTester tester, {
    String destination = 'mulund',
    String? alight,
    String? wrongWay,
    bool reached = false,
  }) async {
    final service = FakeRideServiceClient(
      running: true,
      originId: 'kalyan',
      destinationId: destination,
      alightStationId: alight,
      wrongWayStationId: wrongWay,
      destinationReached: reached,
      startedAt: DateTime(2027, 1, 2, 6, 45),
    );
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) => db),
          onboardingSeenProvider.overrideWith((ref) async => true),
          stationRepositoryProvider.overrideWith((ref) async => repo),
          permissionsGatewayProvider.overrideWithValue(
            FakePermissions(alwaysGranted: true),
          ),
          audioOutputGatewayProvider.overrideWithValue(_ConnectedAudio()),
          commitAnnouncerProvider.overrideWithValue(_QuietAnnouncer()),
          fixAcquirerProvider.overrideWithValue(
            () async => throw StateError('no GPS under test'),
          ),
          rideServiceClientProvider.overrideWithValue(service),
        ],
        child: const CommuteGuardianDebugApp(),
      ),
    );
    await tester.pumpAndSettle();
    return service;
  }

  final missed = find.byKey(const Key('missed_ride_back'));

  testWidgets('the arrival turns into the way back when they are carried past '
      'their stop', (tester) async {
    final service = await pump(tester);
    service.emit(const DestinationReached());
    await tester.pumpAndSettle();
    expect(find.text("You've arrived at"), findsOneWidget);
    expect(missed, findsNothing);

    service.emit(const AlightingAt('nahur'));
    await tester.pumpAndSettle();
    expect(find.byType(ArrivalScreen), findsOneWidget);
    expect(find.text('You passed Mulund. It is alright.'), findsOneWidget);
    expect(find.textContaining('at Nahur', findRichText: true), findsOneWidget);
    expect(find.text('Mulund is 1 station back'), findsOneWidget);
    expect(find.text('Take a slow train towards Kalyan.'), findsOneWidget);
    expect(find.text('Save this route?'), findsNothing);
  });

  testWidgets('A STOP PASSED WITH NO GPS STILL OPENS IT. The arrival was never '
      'announced, and that rider had no screen at all', (tester) async {
    final service = await pump(tester);
    expect(find.byType(ArrivalScreen), findsNothing);
    service.emit(const AlightingAt('nahur'));
    await tester.pumpAndSettle();
    expect(missed, findsOneWidget);
  });

  testWidgets('and so does an app the phone had closed', (tester) async {
    await pump(tester, alight: 'nahur');
    expect(missed, findsOneWidget);
  });

  testWidgets('an arrival the phone had closed comes back as well', (
    tester,
  ) async {
    await pump(tester, reached: true);
    expect(find.text("You've arrived at"), findsOneWidget);
  });

  testWidgets('THE STOP ITSELF IS NOT A MISSED STOP, which every ride reports '
      'at its start', (tester) async {
    final service = await pump(tester);
    service.emit(const AlightingAt('mulund'));
    await tester.pumpAndSettle();
    expect(find.byType(ArrivalScreen), findsNothing);
  });

  testWidgets('nor is the near side of a foot bridge', (tester) async {
    // A ride to Prabhadevi gets off at Parel, so the two names differ on a ride
    // that went to plan.
    final journey = repo.planner.plan(
      originId: 'kalyan',
      destinationId: 'prabhadevi',
    );
    final service = await pump(tester, destination: 'prabhadevi');
    service.emit(AlightingAt(journey.destinationStationId));
    await tester.pumpAndSettle();
    expect(missed, findsNothing);
  });

  testWidgets('Ride back ends this ride and starts one from where they stand', (
    tester,
  ) async {
    const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'requestPermissions'
          ? {for (final p in call.arguments as List) p as int: 1}
          : 1,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = await pump(tester, alight: 'nahur');
    await tester.tap(missed);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(
      service.commands.where((c) => c == 'stopRide' || c.startsWith('startR')),
      ['stopRide', 'startRide:nahur->mulund'],
    );
    expect(find.byType(ArrivalScreen), findsNothing);
    expect(find.byType(TravelModeScreen), findsOneWidget);
  });

  testWidgets('the ride screen says so when the train goes the other way, and '
      'takes it back when they turn round', (tester) async {
    final service = await pump(tester);
    expect(find.byType(TravelModeScreen), findsOneWidget);

    service.emit(WrongWay('shahad', at: DateTime(2027, 1, 2, 6, 52)));
    await tester.pumpAndSettle();
    expect(find.byType(WrongWayScreen), findsOneWidget);
    expect(find.text('near Shahad'), findsOneWidget);
    expect(find.text('6:45'), findsOneWidget);
    expect(find.text('6:52'), findsOneWidget);

    service.emit(const WrongWay(null));
    await tester.pumpAndSettle();
    expect(find.byType(WrongWayScreen), findsNothing);
    expect(find.byType(TravelModeScreen), findsOneWidget);
  });

  testWidgets('THE RIDER MAY OVERRULE IT, and the ride goes on', (
    tester,
  ) async {
    final service = await pump(tester, wrongWay: 'shahad');
    await tester.tap(find.byKey(const Key('wrong_way_keep_going')));
    await tester.pumpAndSettle();
    expect(find.byType(WrongWayScreen), findsNothing);
    expect(find.byType(TravelModeScreen), findsOneWidget);
    expect(service.commands, contains('dismissWrongWay'));
    expect(service.commands, isNot(contains('stopRide')));
  });

  testWidgets('a station on the route takes it back too', (tester) async {
    final service = await pump(tester, wrongWay: 'shahad');
    service.emit(const RideProgressed(1));
    await tester.pumpAndSettle();
    expect(find.byType(WrongWayScreen), findsNothing);
  });

  testWidgets('End journey works from the wrong-way screen', (tester) async {
    final service = await pump(tester, wrongWay: 'shahad');
    final hold = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('end_journey'))),
    );
    await tester.pump(const Duration(milliseconds: 1300));
    await hold.up();
    // The battery read after a ride may take two seconds.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(service.commands, contains('stopRide'));
    expect(find.byType(WrongWayScreen), findsNothing);
  });

  test('the words the service sends are read back', () {
    WrongWay read(String id) =>
        parseServiceData(<String, dynamic>{
              'wrongWayStationId': id,
              'wrongWayAtMs': 5000,
            }).single
            as WrongWay;
    expect(read('shahad').stationId, 'shahad');
    expect(read('shahad').at, DateTime.fromMillisecondsSinceEpoch(5000));
    expect(read('').stationId, isNull);
  });

  test('the train back is named by the end of its line', () {
    expect(repo.planner.towards('nahur', 'mulund')?.name, 'Kalyan');
    expect(repo.planner.towards('shahad', 'kalyan')?.name, 'Kalyan');
    expect(repo.planner.towards('nahur', 'bandra'), isNull);
    // Shared track: the line being ridden names the train.
    String? on(String line, String from, String to) =>
        repo.planner.towards(from, to, lineId: line)?.name;
    expect(on('harbour_csmt_panvel', 'csmt', 'masjid'), 'Panvel');
    expect(on('central_csmt_kalyan', 'csmt', 'masjid'), 'Kalyan');
    expect(on('harbour_csmt_goregaon', 'bandra', 'andheri'), 'Goregaon');
    expect(on('harbour_csmt_goregaon', 'andheri', 'bandra'), 'CSMT');
    expect(on('trans_harbour_thane_vashi', 'thane', 'airoli'), 'Vashi');
  });
}

class _ConnectedAudio extends AudioOutputGateway {
  @override
  Future<bool> earphonesConnected() async => true;
}

class _QuietAnnouncer extends CommitAnnouncer {
  @override
  Future<bool> speak(String line, {required AppLanguage language}) async =>
      true;

  @override
  Future<void> warmUp() async {}
}
