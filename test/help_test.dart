import 'dart:io';

import 'package:commute_guardian/data/app_database.dart';
import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/main.dart';
import 'package:commute_guardian/screens/help_screen.dart';
import 'package:commute_guardian/screens/onboarding_screen.dart'
    show permissionsGatewayProvider;
import 'package:commute_guardian/screens/ride_orchestration.dart';
import 'package:commute_guardian/services/arrival_estimate.dart';
import 'package:commute_guardian/services/help_actions.dart';
import 'package:commute_guardian/services/help_message.dart';
import 'package:commute_guardian/services/ride_service_client.dart';
import 'package:commute_guardian/state/help_providers.dart';
import 'package:commute_guardian/state/journey_providers.dart';
import 'package:commute_guardian/state/ride_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_permissions.dart';
import 'support/fake_ride_service_client.dart';

void main() {
  final repo = StationRepository.parse(
    File(StationRepository.assetPath).readAsStringSync(),
  );
  final journey = repo.planner.plan(
    originId: 'kalyan',
    destinationId: 'mulund',
  );
  int at(String id) => journey.chain.indexWhere((s) => s.id == id);
  String time(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

  group('the words', () {
    HelpPlace place(
      int reached, {
      bool atStation = false,
      String? wrongWayNear,
      DateTime? passedAt,
    }) => HelpPlace.of(
      journey: journey,
      reachedIndex: reached,
      atStation: atStation,
      line: repo.linesById['central_csmt_kalyan'],
      towards: 'CSMT',
      passedAt: passedAt,
      wrongWayNear: wrongWayNear,
    );

    test('between two stations, as the owner approved it', () {
      final kalwa = place(at('kalwa'), passedAt: DateTime(2027, 1, 4, 7, 8));
      expect(kalwa.where, 'Between Kalwa and Thane');
      expect(
        kalwa.detail(time),
        'Central line, towards CSMT. Passed Kalwa at 7:08.',
      );
      expect(
        kalwa.message(time: time, position: (lat: 19.190001, lng: 72.99)),
        'I need help. I am on a Central line train towards CSMT, between '
        'Kalwa and Thane. Passed Kalwa at 7:08. My location: '
        'https://maps.google.com/?q=19.19000,72.99000',
      );
    });

    test('standing in a station, before the first one, and at the end', () {
      expect(place(at('thane'), atStation: true).where, 'At Thane');
      expect(place(-1).where, 'Near Kalyan');
      expect(place(journey.chain.length - 1).where, 'At Mulund');
      expect(
        place(-1).message(time: time),
        'I need help. I am on a Central line train towards CSMT, near Kalyan.',
      );
    });

    test('A TRAIN GOING THE OTHER WAY IS NOT BETWEEN TWO OF ITS STATIONS, and '
        'its direction is not claimed', () {
      final wrong = place(0, wrongWayNear: 'Shahad');
      expect(wrong.where, 'Near Shahad');
      expect(wrong.detail(time), 'Central line.');
    });

    test('a phone number, as people type it', () {
      expect(HelpContact.clean('+91 98200-12345'), '+919820012345');
      expect(HelpContact.clean('(022) 2262 0000'), '02222620000');
      expect(HelpContact.clean('98200'), isNull);
      expect(HelpContact.clean('Aai'), isNull);
    });

    test('several people at once, each phone in its own form', () {
      String uri({required bool isIos}) =>
          HelpActions.smsUri(numbers: ['1', '2'], body: 'x', isIos: isIos);
      expect(uri(isIos: false), 'sms:1,2?body=x');
      expect(uri(isIos: true), 'sms:/open?addresses=1,2&body=x');
    });

    test('the message survives the trip to the other app', () {
      const body = 'I need help. https://maps.google.com/?q=19.1,72.9 & more';
      for (final isIos in [true, false]) {
        final uri = HelpActions.smsUri(
          numbers: ['+919820012345'],
          body: body,
          isIos: isIos,
        );
        expect(uri, startsWith('sms:+919820012345${isIos ? '&' : '?'}body='));
        // No bare separator of its own, or the rest is cut off there.
        final sent = uri.split('body=').last;
        expect(sent, isNot(matches(RegExp(r'[&?+ ]'))));
        expect(Uri.decodeComponent(sent), body);
      }
    });
  });

  group('on a ride', () {
    late _Recorder actions;

    Future<FakeRideServiceClient> pump(
      WidgetTester tester, {
      FakeRideServiceClient? ride,
    }) async {
      RideOrchestration.resetAlertLatches();
      tester.view
        ..physicalSize = const Size(393, 852)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      actions = _Recorder();
      final service =
          ride ??
          FakeRideServiceClient(
            running: true,
            originId: 'kalyan',
            destinationId: 'mulund',
            reachedIndex: at('kalwa'),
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
            fixAcquirerProvider.overrideWithValue(
              () async => throw StateError('no GPS under test'),
            ),
            rideServiceClientProvider.overrideWithValue(service),
            helpActionsProvider.overrideWithValue(actions),
          ],
          child: const CommuteGuardianDebugApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open_help')));
      await tester.pumpAndSettle();
      expect(find.byType(HelpScreen), findsOneWidget);
      return service;
    }

    testWidgets('SOS opens it, and OPENING IT CALLS NOBODY', (tester) async {
      final service = await pump(tester);
      expect(actions.log, isEmpty);
      expect(find.text('Between Kalwa and Thane'), findsOneWidget);
      expect(find.text('Central line, towards CSMT.'), findsOneWidget);
      expect(service.commands, isNot(contains('stopRide')));
    });

    testWidgets('a HARBOUR train out of CSMT is not called a Kalyan train', (
      tester,
    ) async {
      await pump(
        tester,
        ride: FakeRideServiceClient(
          running: true,
          originId: 'csmt',
          destinationId: 'vashi',
          reachedIndex: 0,
        ),
      );
      expect(find.text('Harbour line, towards Panvel.'), findsOneWidget);
      expect(find.textContaining('Kalyan'), findsNothing);
    });

    testWidgets('each row opens the right thing', (tester) async {
      final service = await pump(tester);
      service
        ..emit(
          StationTimesEstimated(
            RideTimes(
              passedIndex: at('kalwa'),
              passedAt: DateTime(2027, 1, 4, 7, 8),
            ),
          ),
        )
        ..emit(const ServiceFix(lat: 19.19, lng: 72.99, accuracyM: 8));
      await tester.pumpAndSettle();
      for (final key in ['help_call_112', 'help_call_139', 'help_message']) {
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }
      expect(actions.log.take(2), ['dial 112', 'dial 139']);
      // Nobody saved: the rider picks the person in their own message app.
      expect(actions.log.last, startsWith('write [] I need help.'));
      expect(actions.log.last, contains('Passed Kalwa at 7:08 am.'));
      expect(actions.log.last, endsWith('?q=19.19000,72.99000'));
      // What was shown is what goes.
      expect(
        actions.log.last,
        'write [] ${tester.widget<Text>(find.byKey(const Key('help_message_text'))).data}',
      );
    });

    testWidgets('the place moves with the train', (tester) async {
      final service = await pump(tester);
      service.emit(RideProgressed(at('thane')));
      await tester.pumpAndSettle();
      expect(find.text('Between Thane and Mulund'), findsOneWidget);
    });

    testWidgets('A RIDE THAT ENDS UNDER IT LEAVES THE LAST PLACE UP', (
      tester,
    ) async {
      final service = await pump(tester);
      await service.stopRide();
      service.emit(const RideEndedByService());
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Between Kalwa and Thane'), findsOneWidget);
    });

    testWidgets('a person is saved once, and the row takes their name', (
      tester,
    ) async {
      await pump(tester);
      Future<void> press(String key) async {
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }

      await press('help_edit_contact');
      await tester.enterText(
        find.byKey(const Key('help_contact_name')),
        ' Aai ',
      );
      await tester.enterText(
        find.byKey(const Key('help_contact_number')),
        '98200',
      );
      await press('help_contact_save');
      expect(find.text('Check this number.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('help_contact_number')),
        '98200 12345',
      );
      await press('help_contact_save');
      expect(find.text('Message Aai'), findsOneWidget);
      await press('help_message_0');
      expect(actions.log.single, startsWith('write [9820012345] I need help.'));

      await press('help_edit_contact');
      await press('help_person_0');
      await press('help_contact_remove');
      await press('help_contacts_back');
      expect(find.text('Message someone'), findsOneWidget);
    });

    testWidgets('FIVE PEOPLE AT MOST, and one press reaches all of them', (
      tester,
    ) async {
      await pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HelpScreen)),
      );
      final people = container.read(helpContactsProvider.notifier);
      for (var i = 0; i < 6; i++) {
        await people.save(HelpContact(name: 'P$i', number: '982001234$i'));
      }
      // The same number again is the same person.
      await people.save(const HelpContact(name: 'Aai', number: '9820012340'));
      // And it is still there after the app is closed.
      container.invalidate(helpContactsProvider);
      await tester.pumpAndSettle();
      expect(find.text('Message all 5'), findsOneWidget);
      expect(find.text('Message Aai'), findsOneWidget);
      expect(find.text('Message P5'), findsNothing);

      await tester.ensureVisible(find.byKey(const Key('help_message_all')));
      await tester.tap(find.byKey(const Key('help_message_all')));
      await tester.pumpAndSettle();
      expect(
        actions.log.single,
        startsWith(
          'write [9820012340, 9820012341, 9820012342, 9820012343, 9820012344]',
        ),
      );

      await tester.ensureVisible(find.byKey(const Key('help_edit_contact')));
      await tester.tap(find.byKey(const Key('help_edit_contact')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('help_person_4')), findsOneWidget);
      expect(find.byKey(const Key('help_add_person')), findsNothing);
    });

    testWidgets('a phone with no dialler is told the number', (tester) async {
      await pump(tester);
      actions.answers = false;
      await tester.tap(find.byKey(const Key('help_call_112')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text('This phone did not open its dialler. Dial 112.'),
        findsOneWidget,
      );
    });
  });
}

class _Recorder extends HelpActions {
  final log = <String>[];
  bool answers = true;

  @override
  Future<bool> dial(String number) async {
    log.add('dial $number');
    return answers;
  }

  @override
  Future<bool> write({
    List<String> numbers = const [],
    required String body,
  }) async {
    log.add('write $numbers $body');
    return answers;
  }
}
