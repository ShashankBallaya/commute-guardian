import 'dart:io';

import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/state/journey_providers.dart';
import 'package:commute_guardian/widgets/line_strip.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Against the REAL bundled network, like the planner tests: the window rule's
/// whole job is to read the shipped station data, so a toy line would test the
/// wrong thing.
StationRepository _repo() => StationRepository.parse(
  File('assets/stations/mumbai_suburban.json').readAsStringSync(),
);

void main() {
  test('the rider sits in the middle, two either side', () {
    final window = LineWindow.around(_repo(), 'dombivli')!;

    expect(window.stationNames, hasLength(LineWindow.size));
    expect(window.currentIndex, 2);
    expect(window.stationNames[2], 'Dombivli');
  });

  test('AT A TERMINUS THE WINDOW SLIDES, it does not pad with blanks', () {
    // Nothing sits behind CSMT, so the rider is at the top of a full window
    // looking at four ahead. Padding would spend two of five rows on nothing.
    final window = LineWindow.around(_repo(), 'csmt')!;

    expect(window.stationNames, hasLength(LineWindow.size));
    expect(window.currentIndex, 0);
    expect(window.stationNames.first, 'CSMT');
  });

  test('the far end slides the other way', () {
    final window = LineWindow.around(_repo(), 'kasara')!;

    expect(window.stationNames, hasLength(LineWindow.size));
    expect(window.currentIndex, LineWindow.size - 1);
    expect(window.stationNames.last, 'Kasara');
  });

  test('A STATION ON SEVERAL LINES PICKS ONE AND KEEPS PICKING IT', () {
    // Kurla is Central and Harbour. Which one the strip shows matters far less
    // than showing the same one every launch: a window that flips between two
    // lines under a still rider reads as a bug, and this screen has no way to
    // ask which train they are waiting for.
    final repo = _repo();
    final first = LineWindow.around(repo, 'kurla')!;
    for (var i = 0; i < 5; i++) {
      expect(
        LineWindow.around(repo, 'kurla')!.stationNames,
        first.stationNames,
      );
    }
    expect(first.stationNames[first.currentIndex], 'Kurla');
  });

  test('no fix, no window', () {
    expect(LineWindow.around(_repo(), null), isNull);
    expect(LineWindow.around(null, 'kurla'), isNull);
  });

  test('THE TWO HALVES OF DADAR SHOW DIFFERENT LINES', () {
    // They are different stations on different lines, and after the 25 Aug
    // rename they are named so. A rider at Dadar Western must not be shown the
    // Central main.
    final repo = _repo();
    final central = LineWindow.around(repo, 'dadar')!;
    final western = LineWindow.around(repo, 'dadar_western')!;

    expect(central.stationNames[central.currentIndex], 'Dadar Central');
    expect(western.stationNames[western.currentIndex], 'Dadar Western');
    expect(central.stationNames, isNot(western.stationNames));
  });

  test('A BRANCH SEES THROUGH ITS JUNCTION ONTO THE TRUNK', () {
    // Found on the 3T rather than here: standing at Shahad the strip drew the
    // rider second from the top, as though nothing existed behind him. Shahad
    // is on the Kasara branch, whose list BEGINS at Kalyan, and a Kasara train
    // runs through Kalyan onto the trunk while the rider sits still.
    final window = LineWindow.around(_repo(), 'shahad')!;

    expect(window.currentIndex, 2, reason: 'centred, not pinned to the top');
    expect(window.stationNames[0], 'Thakurli');
    expect(window.stationNames[1], 'Kalyan');
    expect(window.stationNames[2], 'Shahad');
    expect(window.stationNames[3], 'Ambivli');
  });

  test(
    'THE TRUNK STOPS AT AN AMBIGUOUS JUNCTION rather than picking a branch',
    () {
      // Kalyan carries two through services, Kasara and Karjat. From the trunk
      // there is no single answer to what lies beyond it, and a strip that picked
      // one would be telling a Karjat rider about Kasara.
      final window = LineWindow.around(_repo(), 'kalyan')!;

      expect(window.stationNames.last, 'Kalyan');
      expect(window.currentIndex, LineWindow.size - 1);
    },
  );

  test('AT A REAL TERMINUS THE RAIL STOPS, it does not fade into nothing', () {
    // CSMT is the end of the Central main. A fade says "there is more line
    // here", and there is not: it would promise a stretch of Mumbai that does
    // not exist. The far end of the same window still fades, because that end
    // really does carry on.
    final window = LineWindow.around(_repo(), 'csmt')!;

    expect(window.continuesBefore, isFalse);
    expect(window.continuesAfter, isTrue);
  });

  test('BOTH ENDS FADE IN THE MIDDLE OF A LINE', () {
    final window = LineWindow.around(_repo(), 'dombivli')!;

    expect(window.continuesBefore, isTrue);
    expect(window.continuesAfter, isTrue);
  });

  test('A TRUNCATED CORRIDOR STILL FADES, because the line does carry on', () {
    // The strip stops at Kalyan from the trunk because two branches leave it
    // and no single strip can draw both. That is OUR limit, not the network's,
    // and a hard stop there would call Kalyan the end of the Central main.
    final window = LineWindow.around(_repo(), 'kalyan')!;

    expect(window.stationNames.last, 'Kalyan');
    expect(
      window.continuesAfter,
      isTrue,
      reason: 'Kasara and Karjat are past it',
    );
  });

  test('A STATION WITH A HARBOUR SERVICE IS STILL A WESTERN STATION', () {
    final window = LineWindow.around(_repo(), 'andheri')!;
    expect(window.lineId, startsWith('western'));
    expect(LineWindow.around(_repo(), 'kurla')!.lineId, startsWith('central'));
  });

  test(
    'a small phone gets fewer stations and still knows the line goes on',
    () {
      final near = LineWindow.around(_repo(), 'thane')!.near(1);
      expect(near.stationNames, hasLength(3));
      expect(near.stationNames[near.currentIndex], 'Thane');
      expect(near.continuesBefore, isTrue);
      expect(near.continuesAfter, isTrue);
    },
  );

  group('THE WINDOW CROSSFADES WHEN THE RIDER MOVES, 27 Aug 2026', () {
    Widget strip(LineWindow window, {bool reduceMotion = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: MaterialApp(home: Scaffold(body: _line(window))),
    );

    const before = LineWindow(
      stationNames: ['Thane', 'Kalwa', 'Mumbra', 'Diva', 'Kopar'],
      currentIndex: 2,
      continuesBefore: true,
      continuesAfter: true,
    );
    const after = LineWindow(
      stationNames: ['Kalwa', 'Mumbra', 'Diva', 'Kopar', 'Dombivli'],
      currentIndex: 2,
      continuesBefore: true,
      continuesAfter: true,
    );

    // NEVER pumpAndSettle IN THIS GROUP. The halo repeats for the life of the
    // widget, so there is no quiet frame to settle to and pumpAndSettle times
    // out after ten seconds. Pump explicit frames instead, which is what
    // measuring a 200 ms transition wants anyway.
    testWidgets('both windows are on screen mid-transition', (tester) async {
      await tester.pumpWidget(strip(before));
      await tester.pump();
      expect(find.text('Thane'), findsOneWidget);
      expect(find.text('Dombivli'), findsNothing);

      await tester.pumpWidget(strip(after));
      await tester.pump();
      // PART WAY THROUGH, which is the whole point: an instant swap would
      // never show the two together.
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Thane'),
        findsOneWidget,
        reason: 'the outgoing window is still fading out',
      );
      expect(
        find.text('Dombivli'),
        findsOneWidget,
        reason: 'and the incoming one is fading in',
      );

      // Past the far end of the 200 ms band.
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Thane'), findsNothing);
      expect(find.text('Dombivli'), findsOneWidget);
    });

    testWidgets('REDUCED MOTION SWAPS INSTANTLY, no fade', (tester) async {
      await tester.pumpWidget(strip(before, reduceMotion: true));
      await tester.pump();

      await tester.pumpWidget(strip(after, reduceMotion: true));
      await tester.pump();

      expect(
        find.text('Thane'),
        findsNothing,
        reason: 'a rider who asked for no motion gets the swap, not the fade',
      );
      expect(find.text('Dombivli'), findsOneWidget);
    });

    testWidgets('A REDRAW OF THE SAME WINDOW DOES NOT FADE', (tester) async {
      // The key is what is DRAWN, so an unrelated rebuild (a setState higher
      // up Screen 1, a fix landing that changes nothing) must not blink the
      // strip. This is the guard against keying on something that churns.
      await tester.pumpWidget(strip(before));
      await tester.pump();

      await tester.pumpWidget(strip(before));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Thane'), findsOneWidget);
      expect(find.text('Kalwa'), findsOneWidget);
    });
  });

  group('WHERE THE LINE GOES IS PAINTED, not just decided', () {
    // The window rule above only proves a boolean. Whether the line really runs
    // off the edge is a question about a painter, so these read the pixels.
    Future<bool> reachesTheEdge(WidgetTester tester, LineWindow window) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(key: key, child: _line(window)),
            ),
          ),
        ),
      );
      await tester.pump();
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      // runAsync, because toImage waits on the real engine and a widget test's
      // fake async never lets that future complete.
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = (await image.toByteData())!;
        for (var y = 0; y < image.height; y++) {
          final i = (y * image.width + image.width - 3) * 4;
          if (data.getUint8(i + 3) > 200) return true;
        }
        return false;
      }))!;
    }

    testWidgets('it turns off the screen when the line goes on', (
      tester,
    ) async {
      expect(
        await reachesTheEdge(
          tester,
          const LineWindow(
            stationNames: ['Diva', 'Kopar', 'Dombivli', 'Thakurli', 'Kalyan'],
            currentIndex: 4,
            continuesBefore: true,
            continuesAfter: true,
          ),
        ),
        isTrue,
      );
    });

    testWidgets('it stops dead at a real terminus', (tester) async {
      // Running on here would promise a stretch of Mumbai that does not exist.
      expect(
        await reachesTheEdge(
          tester,
          const LineWindow(
            stationNames: ['Byculla', 'Sandhurst Road', 'Masjid', 'CSMT'],
            currentIndex: 3,
            continuesBefore: true,
            continuesAfter: false,
          ),
        ),
        isFalse,
      );
    });
  });
}

Widget _line(LineWindow window) => HomeLine(
  window: window,
  state: GpsState.located,
  stationName: window.stationNames[window.currentIndex],
  onRetry: () {},
  width: 400,
  topInset: 0,
  room: 700,
);
