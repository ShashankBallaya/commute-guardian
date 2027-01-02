import 'dart:io';

import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/models/journey.dart';
import 'package:commute_guardian/screens/travel_mode_screen.dart';
import 'package:commute_guardian/widgets/pulse_switch.dart';
import 'package:commute_guardian/services/arrival_estimate.dart';
import 'package:commute_guardian/widgets/coach_display.dart';
import 'package:commute_guardian/widgets/station_line.dart';
import 'package:commute_guardian/widgets/trip_bar.dart';
import 'package:commute_guardian/theme/app_theme.dart';
import 'package:commute_guardian/theme/palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Screen 4, Travel Mode. Frame approved 16 Jul 2026 (v2), built 29 Jul.
///
/// Everything here is drawn from ONE number, reachedIndex, published by the
/// service's own RideProgress. There is no second projector.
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

  late StationRepository repo;
  late Journey journey;

  // The real font. The desk's own has letters twice as wide, and what fits
  // beside a name is part of what is tested here.
  setUpAll(() async {
    final font = File('assets/fonts/HankenGrotesk.ttf').readAsBytesSync();
    await (FontLoader(
      'Hanken Grotesk',
    )..addFont(Future.value(ByteData.sublistView(font)))).load();
  });

  setUpAll(() {
    repo = StationRepository.parse(
      File(StationRepository.assetPath).readAsStringSync(),
    );
    journey = repo.planner.plan(originId: 'thane', destinationId: 'kalyan');
  });

  Future<({List<int> ends})> pump(
    WidgetTester tester, {
    required int reachedIndex,
    bool atStation = false,
    WakeChoice choice = WakeChoice.oneStationBefore,
    RideTiming timing = noTiming,
    RideTimes times = RideTimes.none,
    double? kmh,
    VoidCallback? onOpenMap,
    bool settle = true,
    bool wakeEnabled = true,
    List<bool>? wakeTaps,
    bool crowdMode = false,
    int? pulseIntervalSeconds = 180,
    List<bool>? crowdTaps,
  }) async {
    final ends = <int>[];
    // A phone, not the 800x600 window a test gets by default.
    tester.view
      ..physicalSize = const Size(412, 915)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: commuteGuardianTheme(Palette.dark),
        home: TravelModeScreen(
          wakeEnabled: wakeEnabled,
          onWakeEnabled: (on) => wakeTaps?.add(on),
          crowdMode: crowdMode,
          pulseIntervalSeconds: pulseIntervalSeconds,
          onCrowdMode: (on) => crowdTaps?.add(on),
          journey: journey,
          reachedIndex: reachedIndex,
          atStation: atStation,
          wakeChoice: choice,
          timing: timing,
          times: times,
          tripBar: (bar) => bar(kmh),
          onOpenMap: onOpenMap,
          onEndJourney: () => ends.add(1),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
    return (ends: ends);
  }

  testWidgets('the countdown is what is still ahead, not what has passed', (
    tester,
  ) async {
    // Thane to Kalyan. At the origin nothing is reached yet, so every station
    // after it is still to come.
    await pump(tester, reachedIndex: 0);
    final remaining = journey.chain.length - 1;
    expect(find.text('$remaining'), findsOneWidget);
    expect(find.text('stations to go'), findsOneWidget);
    expect(find.text('Kalyan'), findsOneWidget);
  });

  /// Three minutes a station from now, for the next [ahead] stations.
  RideTimes known(int passed, {int ahead = 3}) {
    final now = DateTime.now();
    return RideTimes(
      passedIndex: passed,
      passedAt: now.subtract(const Duration(minutes: 1)),
      expected: [
        for (var i = 0; i < journey.chain.length; i++)
          i > passed && i <= passed + ahead
              ? now.add(Duration(minutes: 3 * (i - passed), seconds: 5))
              : null,
      ],
    );
  }

  testWidgets('the display names the next station in both languages', (
    tester,
  ) async {
    await pump(
      tester,
      reachedIndex: 1,
      timing: (arrival: null, nextMinutes: 3, held: false),
    );
    final display = find.byType(CoachDisplay);
    Finder inside(String text) => find.descendant(
      of: display,
      matching: find.textContaining(text, findRichText: true),
    );
    expect(inside(journey.chain[2].name), findsWidgets);
    expect(inside(journey.chain[2].nameMr), findsWidgets);
    expect(inside('Next station'), findsWidgets);
    expect(inside('3 min'), findsWidgets);

    await pump(tester, reachedIndex: 1);
    expect(
      find.textContaining(RegExp(r'\d min$')),
      findsNothing,
      reason: 'none known',
    );
  });

  testWidgets('a station with a known time shows it, the others show none', (
    tester,
  ) async {
    final times = known(1);
    await pump(tester, reachedIndex: 1, times: times);
    String words(DateTime at) =>
        '${at.hour % 12 == 0 ? 12 : at.hour % 12}:${'${at.minute}'.padLeft(2, '0')}';
    for (final i in [2, 3, 4]) {
      final time = find.descendant(
        of: find.byType(StationLine),
        matching: find.text(words(times.at(i)!)),
      );
      expect(time, findsOneWidget);
      expect(
        tester.getCenter(time).dy,
        closeTo(
          tester
              .getCenter(
                find.descendant(
                  of: find.byType(StationLine),
                  matching: find.text(journey.chain[i].name),
                ),
              )
              .dy,
          3,
        ),
      );
    }
    // The rider's own clock, the station passed and the three above. No more.
    expect(
      find.descendant(
        of: find.byType(StationLine),
        matching: find.textContaining(RegExp(r'^\d+:\d\d$')),
      ),
      findsNWidgets(5),
    );
  });

  group('THE BELL IS WHERE THE ALARM STARTS', () {
    testWidgets('one station before the stop, with the minutes left', (
      tester,
    ) async {
      final before = journey.chain.length - 2;
      await pump(tester, reachedIndex: before - 2, times: known(before - 2));
      expect(find.text('Wakes you in 6 min'), findsOneWidget);
      expect(
        tester.getCenter(find.text('Wakes you in 6 min')).dy,
        closeTo(tester.getCenter(find.text(journey.chain[before].name)).dy, 20),
      );
    });

    testWidgets('no minutes are promised when none are known', (tester) async {
      await pump(tester, reachedIndex: 2);
      expect(find.text('Wakes you here'), findsOneWidget);
      expect(find.textContaining('Wakes you in'), findsNothing);
    });

    testWidgets('it goes when the alarm is off', (tester) async {
      await pump(tester, reachedIndex: 2, wakeEnabled: false);
      expect(find.textContaining('Wakes you'), findsNothing);
    });

    testWidgets('a change of trains has its own', (tester) async {
      final change = repo.planner.plan(
        originId: 'ghansoli',
        destinationId: 'kalyan',
      );
      expect(change.interchanges, hasLength(1));
      tester.view
        ..physicalSize = const Size(412, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: TravelModeScreen(
            wakeEnabled: true,
            onWakeEnabled: _ignore,
            crowdMode: false,
            pulseIntervalSeconds: 180,
            onCrowdMode: _ignore,
            journey: change,
            reachedIndex: 0,
            wakeChoice: WakeChoice.oneStationBefore,
            onEndJourney: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Wakes you here'), findsNWidgets(2));
      expect(find.text('Change here'), findsOneWidget);

      // On the way to the change the display has the colour of the train the
      // rider is on, as the count above it does.
      final at = change.chain.indexWhere(
        (s) => s.id == change.interchanges.single.stationId,
      );
      Future<Color> display(int reached) async {
        await tester.pumpWidget(
          MaterialApp(
            home: TravelModeScreen(
              wakeEnabled: true,
              onWakeEnabled: _ignore,
              crowdMode: false,
              pulseIntervalSeconds: 180,
              onCrowdMode: _ignore,
              journey: change,
              linesById: repo.linesById,
              reachedIndex: reached,
              wakeChoice: WakeChoice.oneStationBefore,
              onEndJourney: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        return tester.widget<CoachDisplay>(find.byType(CoachDisplay)).color;
      }

      final before = await display(at - 2);
      expect(await display(at - 1), before);
      expect(await display(at), isNot(before));
    });
  });

  group('THE TRIP BAR', () {
    testWidgets('speed, time left, and a tap that opens the rest', (
      tester,
    ) async {
      var opened = 0;
      await pump(
        tester,
        reachedIndex: 2,
        kmh: 72,
        timing: (arrival: (from: 12, to: 16), nextMinutes: 3, held: false),
        onOpenMap: () => opened++,
      );
      expect(find.text('72'), findsOneWidget);
      expect(find.text('12 to 16 min'), findsOneWidget);
      await tester.tap(find.byKey(const Key('open_map')));
      expect(opened, 1);
    });

    testWidgets('no reading is not a standing train', (tester) async {
      await pump(tester, reachedIndex: 2);
      expect(find.text('Waiting'), findsOneWidget);
      expect(find.text('Stopped'), findsNothing);
      expect(find.textContaining(' km'), findsOneWidget, reason: 'distance');
    });

    testWidgets('the distance follows the train within its leg', (
      tester,
    ) async {
      // Close enough to be written in tenths.
      final near = journey.chain.length - 3;
      String shown() => tester
          .widget<Text>(
            find
                .descendant(
                  of: find.byType(TripBar),
                  matching: find.textContaining(' km'),
                )
                .first,
          )
          .data!;
      await pump(tester, reachedIndex: near);
      final atStation = double.parse(shown().split(' ').first);
      await pump(
        tester,
        reachedIndex: near,
        times: RideTimes(kmLeft: atStation - 0.5),
      );
      expect(
        double.parse(shown().split(' ').first),
        closeTo(atStation - 0.5, 0.06),
      );
      // A value left over from the last leg cannot stretch this one.
      await pump(
        tester,
        reachedIndex: near,
        times: const RideTimes(kmLeft: 500),
      );
      expect(double.parse(shown().split(' ').first), atStation);
    });

    testWidgets('a moving number is never called "Stopped"', (tester) async {
      await pump(tester, reachedIndex: 2, kmh: 72);
      await pump(tester, reachedIndex: 2, kmh: 0, settle: false);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text('0').evaluate().isEmpty) {
          expect(find.text('Stopped'), findsNothing);
        }
      }
      expect(find.text('Stopped'), findsOneWidget);
    });
  });

  testWidgets('the list comes back to the rider by itself', (tester) async {
    final long = repo.planner.plan(originId: 'kalyan', destinationId: 'csmt');
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: commuteGuardianTheme(Palette.dark),
        home: TravelModeScreen(
          wakeEnabled: true,
          onWakeEnabled: _ignore,
          crowdMode: false,
          pulseIntervalSeconds: 180,
          onCrowdMode: _ignore,
          journey: long,
          reachedIndex: 2,
          wakeChoice: WakeChoice.oneStationBefore,
          onEndJourney: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final here = find.text('You are here');
    final at = tester.getTopLeft(here);
    await tester.drag(here, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(here).dy, lessThan(at.dy - 100));
    await tester.pump(const Duration(seconds: 7));
    expect(tester.getTopLeft(here).dy, lessThan(at.dy - 100));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(here), at);
  });

  testWidgets('between two estimates the minutes come from the clock times', (
    tester,
  ) async {
    await pump(tester, reachedIndex: 2, times: known(2));
    expect(
      find.descendant(
        of: find.byType(CoachDisplay),
        matching: find.textContaining('3 min', findRichText: true),
      ),
      findsWidgets,
    );
  });

  group('A STATION PASSES', () {
    testWidgets('no two names sit on top of each other on the way', (
      tester,
    ) async {
      for (final (from, to, at) in [(2, 3, true), (3, 3, false)]) {
        await pump(tester, reachedIndex: from, atStation: !at);
        await pump(tester, reachedIndex: to, atStation: at, settle: false);
        for (var ms = 0; ms <= 440; ms += 20) {
          await tester.pump(const Duration(milliseconds: 20));
          final seen = <(String, Rect)>[];
          for (final element
              in find
                  .descendant(
                    of: find.byType(StationLine),
                    matching: find.byType(Opacity),
                  )
                  .evaluate()) {
            final row = element.widget as Opacity;
            if (row.opacity < 0.35) continue;
            final text = find.descendant(
              of: find.byWidget(row),
              matching: find.byType(Text),
            );
            if (text.evaluate().isEmpty) continue;
            seen.add((
              tester.widget<Text>(text.first).data!,
              tester.getRect(text.first).deflate(4),
            ));
          }
          for (var i = 0; i < seen.length; i++) {
            for (var j = i + 1; j < seen.length; j++) {
              expect(
                seen[i].$2.overlaps(seen[j].$2),
                isFalse,
                reason: '${seen[i].$1} on ${seen[j].$1} at $ms ms',
              );
            }
          }
        }
      }
    });

    testWidgets('another one in the middle of the move breaks nothing', (
      tester,
    ) async {
      await pump(tester, reachedIndex: 2);
      for (final (index, at) in [(3, true), (3, false), (4, true), (5, true)]) {
        await pump(tester, reachedIndex: index, atStation: at, settle: false);
        await tester.pump(const Duration(milliseconds: 90));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('5 stations passed'), findsOneWidget);
      expect(find.text('You are here'), findsNothing);
    });

    testWidgets('nothing travels when the phone removes animations', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pump(tester, reachedIndex: 2);
      await pump(tester, reachedIndex: 3, atStation: true, settle: false);
      await tester.pump(const Duration(milliseconds: 1));
      final name = find.descendant(
        of: find.byType(StationLine),
        matching: find.text(journey.chain[4].name),
      );
      final at = tester.getTopLeft(name);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(name), at);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('one station left reads "station", not "stations"', (
    tester,
  ) async {
    await pump(tester, reachedIndex: journey.chain.length - 2);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('station to go'), findsOneWidget);
    expect(find.text('stations to go'), findsNothing);
  });

  group('a route with no station before the destination but the origin', () {
    // Shahad to Ambivli, adjacent on the Kasara branch. Reported by the owner
    // 13 Aug 2026: the card promised "2 stations before Ambivli" on a route
    // whose whole length is two stations. The count was corrected from two to
    // one on 4 Sep 2026, and this case survives the correction: at chain
    // length 2 the station before the destination is the ORIGIN, which
    // WakeEscalation refuses as a trigger, so the ladder arms on the
    // destination's own approach fence instead.
    Future<void> pumpShort(WidgetTester tester) async {
      final short = repo.planner.plan(
        originId: 'shahad',
        destinationId: 'ambivli',
      );
      expect(
        short.chain,
        hasLength(2),
        reason: 'the fixture is only meaningful if these are adjacent',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: TravelModeScreen(
            wakeEnabled: true,
            onWakeEnabled: (_) {},
            crowdMode: false,
            pulseIntervalSeconds: 180,
            onCrowdMode: (_) {},
            journey: short,
            reachedIndex: 0,
            atStation: true,
            wakeChoice: WakeChoice.oneStationBefore,
            onEndJourney: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('THE CARD DOES NOT PROMISE A STATION THE ROUTE DOES NOT HAVE', (
      tester,
    ) async {
      await pumpShort(tester);

      expect(find.text('2 stations before Ambivli'), findsNothing);
      expect(find.text('1 station before Ambivli'), findsNothing);
      expect(find.text('as you approach Ambivli'), findsOneWidget);
    });

    testWidgets('and a route that IS long enough names the station count', (
      tester,
    ) async {
      // The same control on the ordinary Thane to Kalyan ride, so the fix is
      // a narrowing and not a blanket rewording.
      await pump(tester, reachedIndex: 0);

      expect(find.text('1 station before Kalyan'), findsOneWidget);
    });
  });

  testWidgets('the ride collapses where it has been and names where it is', (
    tester,
  ) async {
    await pump(tester, reachedIndex: 3);
    // Three behind the one it names in full.
    expect(find.text('3 stations passed'), findsOneWidget);
    expect(find.text(journey.chain[3].name), findsOneWidget);
    expect(find.text('You are here'), findsOneWidget);
  });

  testWidgets('at the very start there is nothing to collapse', (tester) async {
    await pump(tester, reachedIndex: -1);
    expect(find.textContaining('stations passed'), findsNothing);
    expect(find.text('You are here'), findsOneWidget);
  });

  testWidgets('the destination is marked as the rider\'s stop', (tester) async {
    await pump(tester, reachedIndex: 0);
    expect(find.bySemanticsLabel('Kalyan, your stop'), findsOneWidget);
  });

  testWidgets('NO TIME IS INVENTED when none is known', (tester) async {
    // A wrong arrival time on this screen is worse than none: the whole product
    // is a promise about when to wake up.
    await pump(tester, reachedIndex: 2);
    expect(find.textContaining(RegExp(r'\d min$')), findsNothing);
    expect(find.text('to your stop'), findsOneWidget);
  });

  group('THE WAKE CARD STATES THE RULE, it does not offer a choice', () {
    // The segmented control was removed on 11 Aug 2026: it changed nothing (the
    // ladder runs on locked rules), a tap could not even redraw the screen, and
    // choosing the distance is a Guardian Plus surface. A control that invites a
    // tap and ignores it is worse than no control on the screen a half-asleep
    // rider is holding.

    testWidgets('it names the rule and the stop, in words', (tester) async {
      await pump(tester, reachedIndex: 2);
      expect(find.text('Wake me up'), findsOneWidget);
      expect(find.text('1 station before Kalyan'), findsOneWidget);
    });

    testWidgets('the other rule reads differently, so it cannot drift', (
      tester,
    ) async {
      await pump(tester, reachedIndex: 2, choice: WakeChoice.onlyDestination);
      expect(find.text('at Kalyan'), findsOneWidget);
      expect(find.text('1 station before Kalyan'), findsNothing);
    });

    testWidgets('NO TAPPABLE SEGMENTS SURVIVE', (tester) async {
      await pump(tester, reachedIndex: 2);
      expect(find.byKey(const Key('wake_last_two')), findsNothing);
      expect(find.byKey(const Key('wake_only_destination')), findsNothing);
    });
  });

  testWidgets('a tap never ends the journey, only a full hold does', (
    tester,
  ) async {
    // The rider is asleep with the phone in a pocket. An accidental brush must
    // not end the ride that is watching for their stop.
    final r = await pump(tester, reachedIndex: 2);

    await tester.tap(find.byKey(const Key('end_journey')));
    await tester.pumpAndSettle();
    expect(r.ends, isEmpty, reason: 'a tap is not a confirmation');

    // A FLUTTER LONG PRESS IS NOT ENOUGH, and that is the fix this pins. It
    // lands at ~500 ms while the fill runs for 1200 ms, so the journey used to
    // end when the bar was about 40 percent across: the screen promised one
    // thing and the button did another.
    await tester.longPress(find.byKey(const Key('end_journey')));
    await tester.pumpAndSettle();
    expect(
      r.ends,
      isEmpty,
      reason: 'releasing before the fill completes must not end the ride',
    );

    // Held for the whole fill.
    final hold = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('end_journey'))),
    );
    await tester.pump(const Duration(milliseconds: 1300));
    await hold.up();
    await tester.pumpAndSettle();
    expect(r.ends, hasLength(1));
  });

  testWidgets('letting go part way cancels, and nothing is confirmed later', (
    tester,
  ) async {
    // A rider who starts the hold and changes their mind must not have the ride
    // end on them a second later.
    final r = await pump(tester, reachedIndex: 2);

    final hold = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('end_journey'))),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await hold.up();
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();

    expect(r.ends, isEmpty);
  });

  testWidgets('it fits a 3T, which the 390pt frame does not prove', (
    tester,
  ) async {
    // The approved frame is 390x844, a TALL phone. The 3T is 1080x1920, which
    // is relatively shorter and narrower, and the first build overflowed there:
    // the wake row wrapped onto three lines and squeezed its own toggle. Same
    // class as the 81 px onboarding overflow on 28 Jul, which no test caught.
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final longest = repo.planner.plan(
      originId: 'thane',
      destinationId: 'kasara',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TravelModeScreen(
          wakeEnabled: true,
          onWakeEnabled: _ignore,
          crowdMode: false,
          pulseIntervalSeconds: 180,
          onCrowdMode: _ignore,
          journey: longest,
          reachedIndex: 2,
          wakeChoice: WakeChoice.oneStationBefore,
          onEndJourney: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final label = tester.widget<Text>(find.text('Wake me up'));
    expect(label.maxLines, 1);
    expect(find.byKey(const Key('end_journey')), findsOneWidget);
  });

  testWidgets('ALARM OFF SAYS WHAT SURVIVES, not only what stopped', (
    tester,
  ) async {
    await pump(tester, reachedIndex: 1, wakeEnabled: false);
    expect(find.text('1 station before Kalyan'), findsNothing);
    expect(
      find.text('Off for this journey. Stations are still announced.'),
      findsOneWidget,
    );
  });

  testWidgets('THERE IS ONE WAKE CONTROL, not two that can disagree', (
    tester,
  ) async {
    await pump(tester, reachedIndex: 1);
    expect(find.byKey(const Key('wake_switch')), findsOneWidget);
    expect(find.textContaining('Wake-up on'), findsNothing);
    final size = tester.getSize(find.byKey(const Key('wake_switch')));
    expect(size.height, greaterThanOrEqualTo(48.0));
  });

  group('CROWD MODE, moved onto this screen 12 Aug 2026', () {
    // It is a decision about the train the rider is standing in, not about
    // their setup: you find out the carriage is packed when the doors open,
    // which is long after you last looked at Settings. Screen 1 was rejected
    // for it, because you have not boarded yet.

    testWidgets('the row states the cadence in force, crowd mode folded in', (
      tester,
    ) async {
      await pump(tester, reachedIndex: 1, pulseIntervalSeconds: 180);
      expect(find.text('Every 3 minutes'), findsOneWidget);

      // 45 s is crowd mode's cadence, and it is said in SECONDS. "0.75
      // minutes" is nobody's idea of a packed train.
      await pump(
        tester,
        reachedIndex: 1,
        crowdMode: true,
        pulseIntervalSeconds: 45,
      );
      expect(find.text('Every 45 seconds'), findsOneWidget);
    });

    testWidgets('a pulse switched off says so rather than going blank', (
      tester,
    ) async {
      // Null is a state the rider chose, not a missing value.
      await pump(tester, reachedIndex: 1, pulseIntervalSeconds: null);
      expect(find.text('Off'), findsOneWidget);
    });

    testWidgets('THE WHOLE ROW IS THE TARGET, not just the switch', (
      tester,
    ) async {
      // A rider aims a thumb at this on a moving train. The switch alone is
      // about 40 px wide, under the 48 dp floor this project measures against.
      final taps = <bool>[];
      await pump(tester, reachedIndex: 1, crowdTaps: taps);

      await tester.tap(find.text('Pocket Pulse'));
      await tester.pumpAndSettle();

      expect(taps, [true], reason: 'tapping the label must toggle it on');
    });

    testWidgets('the switch reports the value it would move to', (
      tester,
    ) async {
      final taps = <bool>[];
      await pump(
        tester,
        reachedIndex: 1,
        crowdMode: true,
        pulseIntervalSeconds: 45,
        crowdTaps: taps,
      );

      // KEYED, because there are TWO switches on this card since 16 Sep 2026:
      // the wake row gained one. `find.byType` would match both and throw.
      await tester.tap(find.byKey(const Key('pulse_switch')));
      await tester.pumpAndSettle();

      expect(taps, [false], reason: 'an on control turns it off');
    });

    testWidgets('THE WAKE ROW OFFERS TOO, and says so with a switch', (
      tester,
    ) async {
      // REVERSED 16 SEP 2026, and the old test is worth keeping in the record.
      // It read "the wake line is still a statement, with no control", pinning
      // a decision called "row one states, row two offers": the alarm was
      // described here and switched by a pill up beside the headline.
      //
      // THE OWNER COULD NOT FIND IT. A row with a switch is this screen's word
      // for "you may change this", and the Pocket Pulse row directly below has
      // one, so a wake row without one taught the rider that the alarm was not
      // theirs to change. That made the one control this product exists for
      // the hardest thing on the screen to discover.
      //
      // What the old test was really protecting is untouched: the pre-warning
      // DISTANCE is still a Guardian Plus surface, and nothing here offers a
      // second way to change leadTimeS. This switches the alarm on and off,
      // which the rider has always been allowed to do.
      await pump(tester, reachedIndex: 1);

      expect(find.text('Wake me up'), findsOneWidget);
      expect(
        find.byType(PulseSwitch),
        findsNWidgets(2),
        reason: 'both rows offer now: the alarm and the pulse',
      );
      expect(find.byKey(const Key('wake_switch')), findsOneWidget);
    });

    testWidgets('the wake switch and the whole wake row both toggle it', (
      tester,
    ) async {
      // The same pair of properties the pulse row is held to. A rider aims a
      // thumb at this on a moving train, so the label has to work as well as
      // the control.
      final taps = <bool>[];
      await pump(tester, reachedIndex: 1, wakeTaps: taps);

      await tester.tap(find.byKey(const Key('wake_switch')));
      await tester.pumpAndSettle();
      expect(taps, [false], reason: 'an armed alarm switches off');

      await tester.tap(find.text('Wake me up'));
      await tester.pumpAndSettle();
      expect(taps, [false, false], reason: 'the label is the target too');
    });
  });

  testWidgets('a long chain scrolls inside the card, it does not overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    // Thane to Kasara is one of the longest legs on the network.
    final longest = repo.planner.plan(
      originId: 'thane',
      destinationId: 'kasara',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TravelModeScreen(
          wakeEnabled: true,
          onWakeEnabled: _ignore,
          crowdMode: false,
          pulseIntervalSeconds: 180,
          onCrowdMode: _ignore,
          journey: longest,
          reachedIndex: 1,
          wakeChoice: WakeChoice.onlyDestination,
          onEndJourney: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.ancestor(
        of: find.text('You are here'),
        matching: find.byType(SingleChildScrollView),
      ),
      findsOneWidget,
    );
  });

  testWidgets('THE STOP STAYS ON SCREEN on a ride too long for the phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    journey = repo.planner.plan(originId: 'csmt', destinationId: 'kasara');
    addTearDown(
      () => journey = repo.planner.plan(
        originId: 'thane',
        destinationId: 'kalyan',
      ),
    );
    await pump(tester, reachedIndex: 0);
    final stop = tester.getRect(find.text('Kasara'));
    final wake = tester.getRect(find.byKey(const Key('wake_switch')));
    expect(stop.bottom, lessThan(wake.top));
    expect(find.text('Kasara').hitTestable(), findsOneWidget);
  });

  group('AT a station reads differently from PAST it', () {
    // THE 9 AUG 2026 RIDE, reported by the owner from the platform: the train
    // stood at Vithalwadi and the screen said he was somewhere after it. The
    // chain is Thane to Kalyan here, so index 1 is Kalwa.

    testWidgets('standing in a station names it as the position', (
      tester,
    ) async {
      await pump(tester, reachedIndex: 1, atStation: true);

      final station = journey.chain[1].name;
      expect(find.text(station), findsOneWidget);
      // ONE row, not two. Naming the station IS the position, so a separate
      // "You are here" underneath it would be the same claim twice, and the
      // second one would be wrong.
      expect(find.text('You are here'), findsNothing);
    });

    testWidgets('between two stations still says you are here', (tester) async {
      await pump(tester, reachedIndex: 1, atStation: false);

      expect(find.text(journey.chain[1].name), findsOneWidget);
      expect(find.text('You are here'), findsOneWidget);
    });

    testWidgets('leaving the platform swaps one state for the other', (
      tester,
    ) async {
      // The transition the rider actually watches: doors close, train pulls
      // out, and the screen has to stop claiming the platform.
      await pump(tester, reachedIndex: 1, atStation: true);
      expect(find.text('You are here'), findsNothing);

      await pump(tester, reachedIndex: 1, atStation: false);
      expect(find.text('You are here'), findsOneWidget);
    });
  });
}

/// These two fixtures build the screen directly to test chain layout, and do
/// not press the crowd-mode control. The tests that do press it pass their own
/// collector through `pump`.
void _ignore(bool _) {}
