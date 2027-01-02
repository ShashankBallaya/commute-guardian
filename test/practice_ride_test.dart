import 'package:commute_guardian/data/app_database.dart';
import 'package:commute_guardian/screens/onboarding_screen.dart';
import 'package:commute_guardian/screens/practice_ride_screen.dart';
import 'package:commute_guardian/screens/wake_alert_screen.dart';
import 'package:commute_guardian/services/oem_guidance.dart';
import 'package:commute_guardian/services/practice_sounds.dart';
import 'package:commute_guardian/services/ride_service_client.dart';
import 'package:commute_guardian/state/readiness_providers.dart';
import 'package:commute_guardian/state/ride_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_permissions.dart';
import 'support/fake_ride_service_client.dart';

class _Sounds extends PracticeSounds {
  final played = <PracticeSound>[];

  @override
  Future<void> play(PracticeSound sound) async => played.add(sound);

  @override
  Future<void> stop() async {}
}

const _noGuidance = OemGuidance(
  family: OemFamily.none,
  brandLabel: '',
  steps: [],
);

/// The practice ride. What is protected: the alarm never ends by itself, a tick
/// is only given for what was really tested, and Skip is always a way out.
void main() {
  setUp(() {
    final dispatcher =
        TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
  });

  late FakeRideServiceClient client;
  late _Sounds sounds;
  late List<String> done;

  Future<void> pump(
    WidgetTester tester, {
    OemGuidance guidance = _noGuidance,
    bool allowed = true,
    double? volume,
    bool settle = true,
  }) async {
    tester.view
      ..physicalSize = const Size(1080, 1920)
      ..padding = const FakeViewPadding(top: 72)
      ..viewPadding = const FakeViewPadding(top: 72)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    client = FakeRideServiceClient()
      ..practiceAllowed = allowed
      ..mediaVolumeValue = volume;
    sounds = _Sounds();
    done = [];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rideServiceClientProvider.overrideWithValue(client),
          practiceSoundsProvider.overrideWithValue(sounds),
          permissionsGatewayProvider.overrideWithValue(FakePermissions()),
          oemGuidanceProvider.overrideWith((ref) async => guidance),
          appDatabaseProvider.overrideWith((ref) {
            final db = AppDatabase.inMemory();
            ref.onDispose(db.close);
            return db;
          }),
        ],
        child: MaterialApp(
          home: PracticeRideScreen(onDone: () => done.add('done')),
        ),
      ),
    );
    if (!settle) return;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> toLock(WidgetTester tester) async {
    await tap(tester, 'practice_next');
    await tap(tester, 'practice_next');
    await tap(tester, 'wake_ack');
  }

  Future<void> lifecycle(
    WidgetTester tester,
    List<AppLifecycleState> to,
  ) async {
    for (final state in to) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
  }

  Future<void> lock(WidgetTester tester) => lifecycle(tester, const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]);

  Future<void> unlock(WidgetTester tester) async {
    await lifecycle(tester, const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  /// Takes the tree down so no timer of the alarm outlives the test.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a station is spoken, and Play speaks it again', (tester) async {
    await pump(tester);
    expect(sounds.played, [PracticeSound.kalwa]);
    expect(find.text('3'), findsOneWidget);
    await tap(tester, 'practice_play');
    expect(sounds.played, [PracticeSound.kalwa, PracticeSound.kalwa]);
    await close(tester);
  });

  testWidgets('A PHONE AT ZERO VOLUME IS TOLD SO on the first screen', (
    tester,
  ) async {
    await pump(tester, volume: 0);
    expect(find.textContaining('Your volume is at zero'), findsOneWidget);
    await close(tester);
  });

  testWidgets('THE ALARM RINGS UNTIL THEY ANSWER, on the real alarm screen', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'practice_next');
    expect(sounds.played.last, PracticeSound.pulse);
    await tap(tester, 'practice_next');
    expect(find.byType(WakeAlertScreen), findsOneWidget);

    await tester.pump(const Duration(seconds: 40));
    expect(find.byType(WakeAlertScreen), findsOneWidget);
    expect(client.commands, isNot(contains('setMediaSession:false')));

    await tap(tester, 'wake_ack');
    expect(find.text('Now lock your phone'), findsOneWidget);
    expect(client.commands, contains('setMediaSession:false'));
    await close(tester);
  });

  testWidgets('a press on the earphones answers it too', (tester) async {
    await pump(tester);
    await tap(tester, 'practice_next');
    await tap(tester, 'practice_next');
    client.emit(const MediaButtonPressed());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Now lock your phone'), findsOneWidget);
    await close(tester);
  });

  testWidgets('locked, spoken, heard: ready', (tester) async {
    await pump(tester);
    await toLock(tester);
    await lock(tester);
    expect(client.commands, contains('goPractice'));
    client.emit(const PracticeReported('spoken'));
    await unlock(tester);
    expect(find.text('Did you hear the station?'), findsOneWidget);
    // The station is spoken twice. Opening the phone after the first ends it.
    expect(client.commands, contains('holdPractice'));

    await tap(tester, 'practice_heard');
    expect(find.text('You\u2019re ready'), findsOneWidget);
    expect(find.byKey(const Key('practice_skip')), findsNothing);
    await tap(tester, 'practice_done');
    expect(done, ['done']);
    await close(tester);
  });

  testWidgets('opened too soon: it waits again, and says so', (tester) async {
    await pump(tester);
    await toLock(tester);
    await lock(tester);
    await unlock(tester);
    expect(client.commands, contains('holdPractice'));
    expect(find.textContaining('That was too soon'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a lock before the service was ready still counts', (
    tester,
  ) async {
    await pump(tester);
    await toLock(tester);
    await lock(tester);
    client.commands.clear();
    client.emit(const PracticeReported('ready'));
    await tester.pump();
    expect(client.commands, ['goPractice']);
    await close(tester);
  });

  testWidgets('NOT TESTED IS NEVER A TICK: a refused service says so', (
    tester,
  ) async {
    await pump(tester, allowed: false);
    await toLock(tester);
    expect(find.text('One thing left'), findsOneWidget);
    expect(find.text('You\u2019re ready'), findsNothing);
    await close(tester);
  });

  testWidgets('heard nothing: the volume it really is, and the maker\u2019s '
      'own steps', (tester) async {
    await pump(
      tester,
      volume: 0.1,
      guidance: oemGuidanceFor(
        const OemDevice(manufacturer: 'Xiaomi', brand: 'Redmi'),
      ),
    );
    await toLock(tester);
    await lock(tester);
    client.emit(const PracticeReported('spoken'));
    await unlock(tester);
    await tap(tester, 'practice_not_heard');
    expect(find.textContaining('It is at 10%'), findsOneWidget);
    expect(find.text('Redmi settings'), findsOneWidget);

    await tap(tester, 'practice_retry');
    expect(find.text('Now lock your phone'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Skip leaves, and takes the practice service with it', (
    tester,
  ) async {
    await pump(tester);
    await toLock(tester);
    await tap(tester, 'practice_skip');
    expect(done, ['done']);
    await close(tester);
    expect(client.commands, contains('stopPractice'));
  });

  testWidgets('Skip in the first second closes cleanly', (tester) async {
    await pump(tester, settle: false);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  test('the service\u2019s words are read', () {
    final event = parseServiceData(<String, dynamic>{'practice': 'spoken'});
    expect((event.single as PracticeReported).state, 'spoken');
  });
}
