import 'dart:io';
import 'dart:ui' as ui;

import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/screens/travel_mode_screen.dart';
import 'package:commute_guardian/services/arrival_estimate.dart';
import 'package:commute_guardian/theme/app_theme.dart';
import 'package:commute_guardian/theme/palette.dart';
import 'package:commute_guardian/widgets/trip_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The desk has no Devanagari font unless one is named.
ThemeData _readable(ThemeData theme) => theme.copyWith(
  textTheme: theme.textTheme.apply(fontFamilyFallback: ['Marathi']),
);

/// THE RIDE SCREEN ON EVERY PHONE, in every state it can be in.
///
/// An overflow is an error Flutter reports. A word cut in half, a stop pushed
/// off the screen or a button under the edge is not, so those are measured.
void main() {
  final repo = StationRepository.parse(
    File(StationRepository.assetPath).readAsStringSync(),
  );
  final shots = Platform.environment['RIDE_SHOTS'];

  const phones = <String, Size>{
    'fold cover 280x653': Size(280, 653),
    'old small 320x568': Size(320, 568),
    '3T 360x640': Size(360, 640),
    'budget 360x800': Size(360, 800),
    'iPhone SE 375x667': Size(375, 667),
    'iPhone 390x844': Size(390, 844),
    'Pixel 412x915': Size(412, 915),
    'iPhone Max 440x956': Size(440, 956),
    'narrow tall 360x880': Size(360, 880),
    'fold open 673x841': Size(673, 841),
    'tablet 800x1280': Size(800, 1280),
  };

  final now = DateTime.now();
  RideTimes known(int passed, int chain, {int ahead = 4}) => RideTimes(
    passedIndex: passed,
    passedAt: now.subtract(const Duration(minutes: 2)),
    expected: [
      for (var i = 0; i < chain; i++)
        i > passed && i <= passed + ahead
            ? now.add(Duration(minutes: 3 * (i - passed)))
            : null,
    ],
  );
  const timed = (arrival: (from: 12, to: 16), nextMinutes: 3, held: false);

  final states =
      <
        String,
        ({
          String from,
          String to,
          int reached,
          bool at,
          bool wake,
          RideTiming timing,
          double? kmh,
          bool times,
        })
      >{
        'riding': (
          from: 'kalyan',
          to: 'mulund',
          reached: 2,
          at: false,
          wake: true,
          timing: timed,
          kmh: 72,
          times: true,
        ),
        'before the start': (
          from: 'kalyan',
          to: 'mulund',
          reached: -1,
          at: false,
          wake: true,
          timing: noTiming,
          kmh: 0,
          times: false,
        ),
        'at a station': (
          from: 'kalyan',
          to: 'mulund',
          reached: 3,
          at: true,
          wake: true,
          timing: timed,
          kmh: 0,
          times: true,
        ),
        'no GPS': (
          from: 'kalyan',
          to: 'mulund',
          reached: 2,
          at: false,
          wake: true,
          timing: noTiming,
          kmh: null,
          times: false,
        ),
        'held': (
          from: 'kalyan',
          to: 'mulund',
          reached: 2,
          at: false,
          wake: true,
          timing: (arrival: (from: 20, to: 31), nextMinutes: null, held: true),
          kmh: 0,
          times: false,
        ),
        'wake off': (
          from: 'kalyan',
          to: 'mulund',
          reached: 2,
          at: false,
          wake: false,
          timing: timed,
          kmh: 104,
          times: true,
        ),
        'longest name': (
          from: 'kasara',
          to: 'csmt',
          reached: 4,
          at: false,
          wake: true,
          timing: noTiming,
          kmh: 98,
          times: true,
        ),
        'longest name next': (
          from: 'dadar',
          to: 'csmt',
          reached: 5,
          at: false,
          wake: true,
          timing: timed,
          kmh: 38,
          times: true,
        ),
        'change of trains': (
          from: 'kalyan',
          to: 'seawoods',
          reached: 5,
          at: false,
          wake: true,
          timing: timed,
          kmh: 61,
          times: true,
        ),
        'at the change': (
          from: 'ghansoli',
          to: 'kalyan',
          reached: 4,
          at: true,
          wake: true,
          timing: noTiming,
          kmh: 0,
          times: false,
        ),
        'two stations': (
          from: 'thane',
          to: 'mulund',
          reached: 0,
          at: true,
          wake: true,
          timing: timed,
          kmh: 0,
          times: true,
        ),
        'arrived': (
          from: 'kalyan',
          to: 'mulund',
          reached: 8,
          at: true,
          wake: true,
          timing: noTiming,
          kmh: 0,
          times: true,
        ),
      };

  setUpAll(() async {
    final font = File('assets/fonts/HankenGrotesk.ttf').readAsBytesSync();
    await (FontLoader(
      'Hanken Grotesk',
    )..addFont(Future.value(ByteData.sublistView(font)))).load();
    final marathi = File('C:/Windows/Fonts/Nirmala.ttc');
    if (shots != null && marathi.existsSync()) {
      final bytes = marathi.readAsBytesSync();
      await (FontLoader(
        'Marathi',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  final part = Platform.environment['RIDE_PHONES'];
  for (final MapEntry(key: phone, value: size) in phones.entries) {
    if (part != null && !part.split(',').any(phone.contains)) continue;
    for (final MapEntry(key: state, value: ride) in states.entries) {
      testWidgets('$phone, $state', (tester) async {
        final journey = repo.planner.plan(
          originId: ride.from,
          destinationId: ride.to,
        );
        final reached = ride.reached.clamp(-1, journey.chain.length - 1);
        for (final scale in [1.0, 1.3, 2.0]) {
          final light = scale == 1.3;
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size
            ..padding = const FakeViewPadding(top: 28, bottom: 20);
          addTearDown(tester.view.reset);
          final key = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: MaterialApp(
                key: ValueKey(scale),
                debugShowCheckedModeBanner: false,
                theme: _readable(
                  commuteGuardianTheme(light ? Palette.light : Palette.dark),
                ),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                    disableAnimations: true,
                  ),
                  child: child!,
                ),
                home: TravelModeScreen(
                  journey: journey,
                  linesById: repo.linesById,
                  reachedIndex: reached,
                  atStation: ride.at,
                  wakeChoice: WakeChoice.oneStationBefore,
                  wakeEnabled: ride.wake,
                  onWakeEnabled: (_) {},
                  crowdMode: true,
                  pulseIntervalSeconds: 45,
                  onCrowdMode: (_) {},
                  onEndJourney: () {},
                  timing: ride.timing,
                  times: ride.times
                      ? known(reached, journey.chain.length)
                      : RideTimes.none,
                  corner: const SizedBox.square(dimension: 48),
                  tripBar: (bar) => bar(ride.kmh),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(seconds: 1));
          final where = '$phone, $state, text x$scale';
          expect(tester.takeException(), isNull, reason: where);

          final screen = Rect.fromLTWH(0, 28, size.width, size.height - 48);
          void whole(Finder finder, String what) {
            final box = tester.getRect(finder);
            expect(
              box.left >= screen.left - 0.5 &&
                  box.right <= screen.right + 0.5 &&
                  box.top >= screen.top - 0.5 &&
                  box.bottom <= screen.bottom + 0.5,
              isTrue,
              reason: '$where: $what is off the screen, $box',
            );
          }

          whole(find.byKey(const Key('end_journey')), 'End journey');
          whole(find.byType(TripBar), 'the trip bar');
          if (scale == 1.0 && size.width >= 360) {
            expect(
              find.textContaining('Next station', findRichText: true),
              reached < journey.chain.length - 1 ? findsWidgets : findsNothing,
              reason: '$where: the label of the display',
            );
          }
          if (reached < journey.chain.length - 1) {
            whole(
              find.bySemanticsLabel('${journey.chain.last.name}, your stop'),
              'the stop',
            );
          }
          for (final paragraph in tester.renderObjectList<RenderParagraph>(
            find.byType(RichText),
          )) {
            if (!paragraph.didExceedMaxLines) continue;
            stdout.writeln('CUT $where: ${paragraph.text.toPlainText()}');
          }

          if (shots != null) {
            final name = '$phone $state $scale'.replaceAll(' ', '_');
            await tester.runAsync(() async {
              final image =
                  await (key.currentContext!.findRenderObject()!
                          as RenderRepaintBoundary)
                      .toImage(pixelRatio: 2);
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              File(
                '$shots/$name.png',
              ).writeAsBytesSync(bytes!.buffer.asUint8List());
            });
          }
        }
      });
    }
  }
}
