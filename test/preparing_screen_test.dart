import 'package:commute_guardian/screens/preparing_screen.dart';
import 'package:commute_guardian/services/route_legs.dart';
import 'package:commute_guardian/widgets/app_buttons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Screen 3, Preparing. State A (waiting for a fix), frame approved 29 Jul 2026.
void main() {
  /// [remaining] null is the wait for a fix. Reduced motion, because the dot
  /// breathes for ever and pumpAndSettle would wait for it.
  Future<int Function()> pumpStart(
    WidgetTester tester, {
    double? remaining,
    StartCheck? sound = const StartCheck('Earphones connected'),
  }) async {
    var cancels = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            disableAnimations: true,
          ),
          child: StartingScreen(
            originName: remaining == null ? null : 'Shahad',
            destinationName: 'Kalyan',
            remaining: remaining == null
                ? null
                : AlwaysStoppedAnimation(remaining),
            stops: remaining == null
                ? const []
                : const [
                    RouteStop('Shahad'),
                    RouteStop('Somewhere'),
                    RouteStop('Kalyan'),
                  ],
            gps: const StartCheck('Strong GPS, within 12 m'),
            sound: sound,
            onCancel: () => cancels++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return () => cancels;
  }

  testWidgets('state A says it is finding the rider and claims nothing else', (
    tester,
  ) async {
    await pumpStart(tester);
    expect(find.text('To Kalyan', findRichText: true), findsOneWidget);
    expect(find.text('Getting ready'), findsOneWidget);
    expect(find.text('Finding you'), findsOneWidget);
    expect(find.text('This can take a few seconds indoors'), findsOneWidget);
    // The checks are listed and none of them has an answer yet.
    expect(find.text('GPS'), findsOneWidget);
    expect(find.text('Strong GPS, within 12 m'), findsNothing);
    expect(find.textContaining('Wakes you'), findsNothing);
  });

  testWidgets('the window names the ride and answers its checks in turn', (
    tester,
  ) async {
    await pumpStart(tester, remaining: 0.9);
    expect(find.text('Starting Travel Mode'), findsOneWidget);
    expect(find.text('Somewhere'), findsOneWidget);
    expect(find.text('2 stations'), findsOneWidget);
    // 300 ms in: the first answer and not the last.
    expect(find.text('Strong GPS, within 12 m'), findsOneWidget);
    expect(find.text('Wake-up alarm'), findsOneWidget);

    await pumpStart(tester, remaining: 0.5);
    expect(find.text('Earphones connected'), findsOneWidget);
    expect(find.text('Wakes you 1 station before Kalyan'), findsOneWidget);
  });

  testWidgets('A READING THE PHONE WOULD NOT GIVE IS LEFT OUT, not guessed', (
    tester,
  ) async {
    await pumpStart(tester, remaining: 0.5, sound: null);
    expect(find.text('Sound'), findsNothing);
    expect(find.text('Wakes you 1 station before Kalyan'), findsOneWidget);
  });

  group('state B, the fix did not land', () {
    Future<({List<String> taps, WidgetTester t})> pumpB(
      WidgetTester tester,
    ) async {
      final taps = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: CannotLocateScreen(
            originName: 'Shahad',
            destinationName: 'Kalyan',
            onRetry: () => taps.add('retry'),
            onSetStation: () => taps.add('set'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (taps: taps, t: tester);
    }

    testWidgets('says what to do, not what went wrong', (tester) async {
      await pumpB(tester);
      expect(find.text("We can't find you yet"), findsOneWidget);
      // The approved frame read "GPS is sow under a station roof".
      expect(
        find.textContaining('GPS is slow under a station roof'),
        findsOneWidget,
      );
      expect(find.textContaining('sow'), findsNothing);
    });

    testWidgets('no ring: nothing progresses until the rider acts', (
      tester,
    ) async {
      await pumpB(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('both ways forward work, and neither is a dead end', (
      tester,
    ) async {
      final r = await pumpB(tester);

      await tester.tap(find.byKey(const Key('cannot_locate_retry')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cannot_locate_set_station')));
      await tester.pumpAndSettle();

      expect(r.taps, ['retry', 'set']);
      // Single-spaced. The frame had "Set  my station".
      expect(find.text('Set my station'), findsOneWidget);
    });

    testWidgets('the contract survives the failure', (tester) async {
      // The rider still needs to know what they picked, especially here: a
      // failed fix is the moment they are most likely to back out.
      await pumpB(tester);
      expect(find.text("We'll wake you up before Kalyan."), findsOneWidget);
    });
  });

  group('state C, background location refused', () {
    Future<List<String>> pumpC(WidgetTester tester) async {
      final taps = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: BackgroundLocationScreen(
            originName: 'Shahad',
            destinationName: 'Kalyan',
            onOpenSettings: () => taps.add('settings'),
            onStartAnyway: () => taps.add('anyway'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return taps;
    }

    testWidgets('the consequence is the headline, not the permission name', (
      tester,
    ) async {
      // A rider does not care what the setting is called. They care that they
      // will sleep past their stop.
      await pumpC(tester);
      expect(
        find.text("We can't wake you with the screen off"),
        findsOneWidget,
      );
    });

    testWidgets('the setting names appear as instructions in the body', (
      tester,
    ) async {
      await pumpC(tester);
      expect(
        find.textContaining('While using the app', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Allow all the time', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('start anyway exists, because a degraded ride beats none', (
      tester,
    ) async {
      final taps = await pumpC(tester);
      await tester.tap(
        find.byKey(const Key('background_location_start_anyway')),
      );
      await tester.pumpAndSettle();
      expect(taps, ['anyway']);
    });

    testWidgets('start anyway is quieter than the fix', (tester) async {
      // Available, never encouraged. If these two ever render alike, the screen
      // is nudging riders toward the choice it exists to discourage.
      await pumpC(tester);

      AppButton button(String key) =>
          tester.widget<AppButton>(find.byKey(Key(key)));
      expect(button('background_location_settings').tone, ButtonTone.tint);
      expect(button('background_location_start_anyway').tone, ButtonTone.quiet);
    });
  });

  group('state D, something will make the ride worse', () {
    const earphones = PrepStep(
      label: "Your earphones aren't connected",
      detail: 'The alarm will play out loud',
      status: PrepStatus.active,
    );
    const volume = PrepStep(
      label: 'Volume is low',
      detail: 'Turn it up so you hear us over the train',
      status: PrepStatus.active,
    );
    const watching = PrepStep(
      label: 'Watching for Kalyan',
      status: PrepStatus.done,
    );

    Future<List<String>> pumpD(
      WidgetTester tester,
      List<PrepStep> steps,
    ) async {
      final taps = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: PreflightScreen(
            originName: 'Shahad',
            destinationName: 'Kalyan',
            steps: steps,
            onStart: () => taps.add('start'),
            onRecheck: () => taps.add('recheck'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return taps;
    }

    testWidgets('the headline counts the warnings, it is never hardcoded', (
      tester,
    ) async {
      // The frame said "Two things" because it drew two. One warning alone must
      // not say "Two".
      await pumpD(tester, const [earphones, volume, watching]);
      expect(find.text('Two things before you doze off'), findsOneWidget);

      await pumpD(tester, const [earphones, watching]);
      expect(find.text('One thing before you doze off'), findsOneWidget);
      expect(find.textContaining('Two things'), findsNothing);
    });

    testWidgets('the green row is not counted as a problem', (tester) async {
      // "Watching for Kalyan" is reassurance, not a warning.
      await pumpD(tester, const [earphones, watching]);
      expect(find.text('One thing before you doze off'), findsOneWidget);
    });

    testWidgets('the two warnings are distinct, not the same line twice', (
      tester,
    ) async {
      // The approved frame repeated "Your earphones aren't connected" over the
      // volume sub-line.
      await pumpD(tester, const [earphones, volume, watching]);
      expect(find.text("Your earphones aren't connected"), findsOneWidget);
      expect(find.text('Volume is low'), findsOneWidget);
      expect(
        find.text('Turn it up so you hear us over the train'),
        findsOneWidget,
      );
    });

    testWidgets('it never blocks: the ride can always start', (tester) async {
      final taps = await pumpD(tester, const [earphones, volume, watching]);
      await tester.tap(find.byKey(const Key('preflight_start')));
      await tester.pumpAndSettle();
      expect(taps, ['start']);
    });

    testWidgets('a re-check is offered so nobody has to guess', (tester) async {
      final taps = await pumpD(tester, const [earphones, watching]);
      await tester.tap(find.byKey(const Key('preflight_recheck')));
      await tester.pumpAndSettle();
      expect(taps, ['recheck']);
    });
  });

  testWidgets('there is a way out, because a fix can hang', (tester) async {
    // A rider whose fix never lands must never be trapped watching a ring.
    for (final (remaining, key) in [
      (null, 'preparing_cancel'),
      (0.5, 'starting_cancel'),
    ]) {
      final cancels = await pumpStart(tester, remaining: remaining);
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      expect(cancels(), 1);
    }
  });
}
