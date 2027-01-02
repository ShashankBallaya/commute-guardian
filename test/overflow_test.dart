import 'dart:io';

import 'package:commute_guardian/data/app_database.dart';
import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/models/app_settings.dart';
import 'package:commute_guardian/models/journey.dart';
import 'package:commute_guardian/screens/arrival_screen.dart';
import 'package:commute_guardian/screens/destination_picker_screen.dart';
import 'package:commute_guardian/screens/history_screen.dart';
import 'package:commute_guardian/screens/home_screen.dart';
import 'package:commute_guardian/screens/oem_guidance_screen.dart';
import 'package:commute_guardian/services/journey_suggestion.dart';
import 'package:commute_guardian/services/oem_guidance.dart';
import 'package:commute_guardian/services/route_legs.dart';
import 'package:commute_guardian/screens/preparing_screen.dart';
import 'package:commute_guardian/screens/route_picker_sheet.dart';
import 'package:commute_guardian/screens/settings_screen.dart';
import 'package:commute_guardian/screens/travel_mode_screen.dart';
import 'package:commute_guardian/screens/wake_alert_screen.dart';
import 'package:commute_guardian/state/journey_providers.dart';
import 'package:commute_guardian/state/ride_providers.dart';
import 'package:commute_guardian/theme/app_theme.dart';
import 'package:commute_guardian/theme/palette.dart';
import 'package:commute_guardian/screens/help_contact_screen.dart';
import 'package:commute_guardian/screens/help_contacts_screen.dart';
import 'package:commute_guardian/screens/help_screen.dart';
import 'package:commute_guardian/screens/wrong_way_screen.dart';
import 'package:commute_guardian/state/help_providers.dart';
import 'package:commute_guardian/services/ride_resume.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_ride_service_client.dart';
import 'support/fake_permissions.dart';
import 'package:commute_guardian/screens/onboarding_screen.dart';
import 'package:commute_guardian/services/practice_sounds.dart';
import 'package:commute_guardian/screens/practice_ride_screen.dart';

/// EVERY SCREEN, AT EVERY SIZE IT WILL MEET. Added 5 Aug 2026.
///
/// Screen 3's 12 px overflow with the keyboard up was found by eye on a device,
/// which is the expensive way and the way that only ever finds the screen you
/// happened to be looking at. This file measures instead: it pumps each screen
/// in each of its states, at the smallest phone we intend to run on and at the
/// 3T's real geometry, and fails on any RenderFlex overflow.
///
/// The sizes are deliberate, not a sweep. 320x568 is the floor (an iPhone SE
/// first generation, and the narrowest Android still in the wild). 360x640 is
/// the owner's 3T, the device every bench runs on. 412x915 is a modern
/// Android, where the failure mode is not overflow but a layout that stops
/// filling the screen, so it is here to keep the others honest.
///
/// The keyboard is a SIZE, not an event: a text field with the keyboard up
/// leaves a phone roughly 260 logical pixels tall, and that is where Screen 3
/// broke. It is applied through viewInsets so Scaffold shrinks the way it does
/// on a real device.
///
/// TEXT SCALE 1.3 IS INCLUDED AND IS NOT COSMETIC. A rider who needs bigger
/// text is disproportionately likely to be the rider who needs to be woken.
void main() {
  late String stationsJson;
  late StationRepository repo;
  late Journey journey;

  /// The longest name in the bundled data, so a row is stressed by real data
  /// rather than by an invented string. Currently Chhatrapati Shivaji Maharaj
  /// Terminus, which is also the busiest station on the line.
  late String longestName;

  setUpAll(() async {
    // The app's own font. The test font draws every letter as a full square,
    // about twice as wide, and measured a phone nobody has.
    final font = File('assets/fonts/HankenGrotesk.ttf').readAsBytesSync();
    await (FontLoader(
      'Hanken Grotesk',
    )..addFont(Future.value(ByteData.sublistView(font)))).load();
    stationsJson = File(StationRepository.assetPath).readAsStringSync();
    repo = StationRepository.parse(stationsJson);
    journey = repo.planner.plan(originId: 'thane', destinationId: 'kalyan');
    final names = repo.stationsById.values.map((s) => s.name).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    longestName = names.first;
  });

  /// One pumped frame, measured. Returns the overflow error if the frame laid
  /// out badly, or null when it is clean.
  ///
  /// Overflow is reported through FlutterError during layout, which the test
  /// binding collects, so takeException is the measurement. It has to be taken
  /// even on the passing path, or a later test inherits it.
  Future<String?> overflowIn(
    WidgetTester tester,
    Widget app, {
    required Size size,
    double keyboard = 0,
    double textScale = 1.0,
    Future<void> Function(WidgetTester)? after,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    // A phone has a clock. Without it the practice alarm lost its title and
    // its Skip on the 3T while every test here passed (30 Dec 2026).
    tester.view.padding = const FakeViewPadding(top: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MediaQuery(
        // Reduced motion, because the rider's dot breathes for ever and there is
        // no quiet frame for pumpAndSettle to find. Nothing here measures it.
        //
        // From the VIEW, so the size and the keyboard are the phone's. A bare
        // MediaQueryData says the screen is zero wide and no keyboard is up,
        // and until 30 Dec 2026 that is what every row in this file was told.
        data: MediaQueryData.fromView(tester.view).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: true,
        ),
        child: app,
      ),
    );
    await tester.pumpAndSettle();
    if (after != null) await after(tester);

    final error = tester.takeException();
    if (error == null) return null;
    // The whole dump, not just the headline: the useful part is the render
    // object it names, which is what says WHICH row on the screen gave way.
    return error.toString();
  }

  /// The matrix every screen runs through. A screen names its own states; this
  /// names the geometry, so the two never drift apart per screen.
  void atEverySize(
    String description,
    Widget Function() build, {
    double keyboard = 0,
    Future<void> Function(WidgetTester)? after,
  }) {
    const sizes = <String, Size>{
      'floor 320x568': Size(320, 568),
      '3T 360x640': Size(360, 640),
      'tall 412x915': Size(412, 915),
    };
    for (final entry in sizes.entries) {
      for (final scale in <double>[1.0, 1.3, 2.0]) {
        testWidgets('$description, ${entry.key}, text x$scale', (tester) async {
          final overflow = await overflowIn(
            tester,
            build(),
            size: entry.value,
            keyboard: keyboard,
            textScale: scale,
            after: after,
          );
          expect(overflow, isNull, reason: overflow ?? '');
        });
      }
    }
  }

  Widget wrap(Widget home, {List<Override> overrides = const []}) {
    return ProviderScope(
      overrides: [
        stationRepositoryProvider.overrideWith(
          (ref) async => StationRepository.parse(stationsJson),
        ),
        fixAcquirerProvider.overrideWithValue(
          () async => throw StateError('no GPS'),
        ),
        appDatabaseProvider.overrideWith((ref) {
          final db = AppDatabase.inMemory();
          ref.onDispose(db.close);
          return db;
        }),
        ...overrides,
      ],
      child: MaterialApp(theme: commuteGuardianTheme(Palette.dark), home: home),
    );
  }

  // ---------------------------------------------------------------- Screen 1

  atEverySize(
    'home, no history',
    () => wrap(HomeScreen(onStartTo: (_) {}, onNew: () {})),
  );

  atEverySize(
    'home, a ride that was cut',
    () => wrap(
      HomeScreen(
        onStartTo: (_) {},
        onNew: () {},
        onResumeRide: () {},
        onPhoneSteps: () {},
      ),
      overrides: [interruptedRideProvider.overrideWith(_CutRide.new)],
    ),
    after: (tester) async =>
        expect(find.byKey(const Key('decline_resume_ride')), findsOneWidget),
  );

  // THE FULLEST Screen 1 CAN EVER BE: the suggestion card on top of three
  // saved routes. The suggestion was added on 8 Aug and it is a FOURTH card on
  // a screen whose cards already ran 95 px past the bottom once, at a raised
  // font size, before FillOrScroll. Measured rather than eyeballed, which is
  // the rule this suite exists to enforce.
  atEverySize(
    'home, suggestion over three saved routes',
    () => wrap(
      HomeScreen(onStartTo: (_) {}, onNew: () {}),
      overrides: [
        journeySuggestionProvider.overrideWith(
          (ref) async => const JourneySuggestion(
            destinationId: 'dadar',
            // The longest realistic name on the network, so the card is
            // measured at its worst rather than at its tidiest.
            destinationName: 'Chhatrapati Shivaji Maharaj Terminus',
            matches: 12,
            isHome: true,
          ),
        ),
        savedRoutesProvider.overrideWith(
          (ref) async => [
            for (final (id, label) in const [
              ('kalyan', 'Home'),
              ('thane', 'Work'),
              ('panvel', 'Mum and Dad'),
            ])
              SavedRoute(
                id: label.hashCode,
                label: label,
                destinationStationId: id,
                destinationName: id,
                createdAt: DateTime(2026, 8, 1),
              ),
          ],
        ),
      ],
    ),
  );

  // ---------------------------------------------------------------- Screen 2

  atEverySize(
    'picker, resting',
    () => wrap(DestinationPickerScreen(onPicked: (_) {})),
  );

  atEverySize(
    'picker, keyboard up',
    () => wrap(DestinationPickerScreen(onPicked: (_) {})),
    keyboard: 300,
  );

  atEverySize(
    'picker, keyboard up and typing',
    () => wrap(DestinationPickerScreen(onPicked: (_) {})),
    keyboard: 300,
    after: (tester) async {
      await tester.enterText(
        find.byKey(const Key('destination_search')),
        'Kal',
      );
      await tester.pumpAndSettle();
    },
  );

  atEverySize(
    'picker, keyboard up and no match',
    () => wrap(DestinationPickerScreen(onPicked: (_) {})),
    keyboard: 300,
    after: (tester) async {
      await tester.enterText(
        find.byKey(const Key('destination_search')),
        'Kalyn',
      );
      await tester.pumpAndSettle();
    },
  );

  // ---------------------------------------------------------------- Screen 3

  atEverySize(
    'preparing, waiting for a fix',
    () => MaterialApp(
      theme: commuteGuardianTheme(Palette.dark),
      home: StartingScreen(
        originName: null,
        destinationName: longestName,
        remaining: null,
        onCancel: () {},
      ),
    ),
  );

  atEverySize(
    'preparing, everything ready',
    () => MaterialApp(
      theme: commuteGuardianTheme(Palette.dark),
      home: StartingScreen(
        originName: longestName,
        destinationName: longestName,
        remaining: const AlwaysStoppedAnimation(0),
        stops: [
          for (final station
              in repo.planner
                  .plan(originId: 'csmt', destinationId: 'kasara')
                  .chain)
            RouteStop(station.name),
        ],
        lastRideMinutes: 128,
        gps: const StartCheck('GPS found, within 120 m'),
        sound: const StartCheck('You will not hear the station names'),
        onCancel: () {},
      ),
    ),
  );

  // ---------------------------------------------------------------- Screen 4

  for (final at in <String, int>{
    'at the origin': -1,
    'mid ride': 3,
    'one to go': 6,
  }.entries) {
    atEverySize(
      'travel mode, ${at.key}',
      () => MaterialApp(
        theme: commuteGuardianTheme(Palette.dark),
        home: TravelModeScreen(
          wakeEnabled: true,
          onWakeEnabled: _ignore,
          crowdMode: false,
          pulseIntervalSeconds: 180,
          onCrowdMode: _ignore,

          journey: journey,
          reachedIndex: at.value,
          wakeChoice: WakeChoice.oneStationBefore,
          timing: const (
            arrival: (from: 12, to: 20),
            nextMinutes: 12,
            held: true,
          ),
          tripBar: (bar) => bar(104),
          onEndJourney: () {},
        ),
      ),
    );
  }

  // --------------------------------------------------------- Practice ride

  for (final (name, taps) in const [
    ('a station', <String>[]),
    ('the alarm', ['practice_next', 'practice_next']),
    ('the lock', ['practice_next', 'practice_next', 'wake_ack']),
  ]) {
    atEverySize(
      'practice ride, $name',
      () => ProviderScope(
        overrides: [
          rideServiceClientProvider.overrideWithValue(
            FakeRideServiceClient()..mediaVolumeValue = 0,
          ),
          practiceSoundsProvider.overrideWithValue(_SilentSounds()),
          permissionsGatewayProvider.overrideWithValue(FakePermissions()),
        ],
        child: MaterialApp(
          theme: commuteGuardianTheme(Palette.dark),
          home: PracticeRideScreen(onDone: () {}),
        ),
      ),
      after: (tester) async {
        for (final key in taps) {
          await tester.tap(find.byKey(Key(key)));
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump(const Duration(milliseconds: 400));
        }
        final error = tester.takeException();
        // The alarm keeps a timer for as long as it rings.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
        if (error != null) throw error as Object;
      },
    );
  }

  // ------------------------------------------------------------ Wake alert

  atEverySize(
    'wake alert, climbing',
    () => MaterialApp(
      theme: commuteGuardianTheme(Palette.dark),
      home: WakeAlertScreen(
        destinationName: longestName,
        lastPassedLine: 'Thakurli passed 19:49',
        climbing: true,
        onAcknowledge: () {},
      ),
    ),
  );

  atEverySize(
    'wake alert, at full volume',
    () => MaterialApp(
      theme: commuteGuardianTheme(Palette.dark),
      home: WakeAlertScreen(
        destinationName: 'Kalyan',
        lastPassedLine: null,
        climbing: false,
        onAcknowledge: () {},
      ),
    ),
  );

  // ---------------------------------------------------------------- Screen 5

  atEverySize(
    'arrival, nothing counting yet',
    () => MaterialApp(
      theme: commuteGuardianTheme(Palette.dark),
      home: ArrivalScreen(
        destinationName: longestName,
        summaryLine: '52 min • 18 stations • Dadar → Kalyan',
        onEndNow: () {},
      ),
    ),
  );

  atEverySize(
    'arrival, counting with the save card',
    () => MaterialApp(
      theme: commuteGuardianTheme(Palette.dark),
      home: ArrivalScreen(
        destinationName: longestName,
        summaryLine: '52 min • 18 stations • Dadar → Kalyan',
        alarmLine: 'Woken at Chhatrapati Shivaji Maharaj Terminus',
        autoEndAt: DateTime(2026, 8, 5, 19, 53),
        clock: () => DateTime(2026, 8, 5, 19, 52, 21),
        onEndNow: () {},
        onExtend: () {},
        onSaveRoute: (_) {},
      ),
    ),
  );

  atEverySize(
    'arrival, typing a name',
    () => MaterialApp(
      theme: commuteGuardianTheme(Palette.dark),
      home: ArrivalScreen(
        destinationName: longestName,
        summaryLine: '52 min • 18 stations • Dadar → Kalyan',
        alarmLine: 'Woken at Chhatrapati Shivaji Maharaj Terminus',
        autoEndAt: DateTime(2026, 8, 5, 19, 53),
        clock: () => DateTime(2026, 8, 5, 19, 52, 21),
        onEndNow: () {},
        onExtend: () {},
        onSaveRoute: (_) {},
      ),
    ),
    keyboard: 260,
    after: (tester) async {
      final other = find.byKey(const Key('save_route_other'));
      await tester.ensureVisible(other);
      await tester.pumpAndSettle();
      await tester.tap(other);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('save_route_name')), findsOneWidget);
    },
  );

  // ---------------------------------------------------------------- Screen 6

  atEverySize(
    'settings',
    () => MaterialApp(
      theme: commuteGuardianTheme(Palette.dark),
      home: SettingsScreen(
        settings: const AppSettings(),
        availableLanguages: const {
          AppLanguage.english,
          AppLanguage.hindi,
          AppLanguage.marathi,
        },
        versionLine: 'Commute Guardian 1.0.0 (1)',
        readiness: const [
          ReadinessItem(label: 'Location, always', state: ReadinessState.ok),
          ReadinessItem(
            label: 'Battery use',
            state: ReadinessState.needsAttention,
            detail: 'Restricted. Android may stop the app mid journey.',
          ),
        ],
        onBack: () {},
        onPulseInterval: (_) {},
        onCrowdMode: (_) {},
        onVibrateWithPulse: (_) {},
        onAnnounceEveryStation: (_) {},
        onShareAnonymousUsage: (_) {},
        onLanguage: (_) {},
      ),
    ),
  );

  // ------------------------------------------------------- The OEM guidance

  // THE LONGEST STEP LIST IN THE SET, because the risk here is height and the
  // worst case is the phone with the most to do. Five steps, and the
  // confirmation below them must survive every size: on the first draft of
  // this screen it did not, and at 360x640 (the 3T) it was never even built.
  atEverySize(
    'oem guidance, five steps',
    () => MaterialApp(
      theme: commuteGuardianTheme(Palette.dark),
      home: OemGuidanceScreen(
        guidance: oemGuidanceFor(
          const OemDevice(manufacturer: 'Xiaomi', brand: 'Redmi'),
        ),
        onBack: () {},
        onOpenSetting: () async => null,
        onAcknowledge: () {},
      ),
    ),
  );

  // ------------------------------------------------------- Screen 3, C7c

  // THE WORST CASE THE PICKER CAN EVER SHOW, and it is real rather than
  // invented: Vasai Road to Kalyan is the ADR 0004 journey that produces the
  // longest list, and its cards carry the extra frequency word as well.
  //
  // The commit window's own via line goes through here too. Both were built on
  // 10 Sep 2026, and this suite exists because two fold bugs shipped from
  // screens that skipped it.
  atEverySize(
    'route picker, the longest list',
    () => wrap(
      Scaffold(
        backgroundColor: Palette.dark.ground,
        body: RoutePickerSheet(
          destinationName: 'Kalyan',
          options: StationRepository.parse(stationsJson).planner
              .planAlternatives(
                originId: 'vasai_road',
                destinationId: 'kalyan',
              ),
          chosenChainIds: null,
        ),
      ),
    ),
  );

  atEverySize(
    'commit window, naming a long corridor',
    () => wrap(
      StartingScreen(
        originName: 'Chhatrapati Shivaji Maharaj Terminus',
        destinationName: 'Kalyan',
        viaLabel: 'via Dadar and Thane',
        remaining: const AlwaysStoppedAnimation(1),
        onCancel: () {},
      ),
    ),
  );

  // ---------------------------------------------------------------- Screen 7

  atEverySize('history, empty', () => wrap(const HistoryScreen()));

  // ------------------------------------------------- When a ride goes wrong

  atEverySize(
    'missed stop',
    () => wrap(
      ArrivalScreen(
        destinationName: 'Chhatrapati Shivaji Maharaj Terminus',
        summaryLine: '52 min',
        onEndNow: () {},
        missed: MissedStop(
          stopName: longestName,
          towardsName: longestName,
          passedAt: DateTime(2027, 1, 4, 19, 8),
          onRideBack: () {},
        ),
      ),
    ),
  );

  atEverySize(
    'wrong direction',
    () => wrap(
      WrongWayScreen(
        originName: longestName,
        destinationName: longestName,
        nearName: longestName,
        startedAt: DateTime(2027, 1, 4, 19, 2),
        at: DateTime(2027, 1, 4, 19, 8),
        onKeepGoing: () {},
        onEndJourney: () {},
        corner: SosButton(onTap: () {}),
      ),
    ),
  );

  final people = [
    for (var i = 0; i < HelpContactsNotifier.most; i++)
      const HelpContact(
        name: 'Chandrashekhar Balasubramaniam',
        number: '+91 98200 12345',
      ),
  ];
  for (final (name, contacts) in [
    ('nobody saved', <HelpContact>[]),
    ('five people', people),
  ]) {
    final saved = [helpContactsProvider.overrideWith(() => _People(contacts))];
    atEverySize(
      'get help, $name',
      () => wrap(HelpScreen(journey: journey), overrides: saved),
    );
    atEverySize(
      'emergency contacts, $name',
      () => wrap(const HelpContactsScreen(), overrides: saved),
    );
    atEverySize(
      'one emergency contact, $name, keyboard up',
      () => wrap(
        HelpContactScreen(index: contacts.isEmpty ? null : 0),
        overrides: saved,
      ),
      keyboard: 260,
    );
  }
}

/// Screen 4 grew a crowd-mode control on 12 Aug 2026. These fixtures do not
/// exercise it; the tests that do pass their own callback.
void _ignore(bool _) {}

class _People extends HelpContactsNotifier {
  _People(this._people);
  final List<HelpContact> _people;
  @override
  Future<List<HelpContact>> build() async => _people;
}

class _CutRide extends InterruptedRideNotifier {
  @override
  Future<InterruptedRide?> build() async => InterruptedRide(
    originId: 'kalyan',
    destinationId: 'csmt',
    startedAt: DateTime.now(),
    reachedIndex: 3,
  );
}

class _SilentSounds extends PracticeSounds {
  @override
  Future<void> play(PracticeSound sound) async {}

  @override
  Future<void> stop() async {}
}
