import 'dart:io';

import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/models/app_settings.dart';
import 'package:commute_guardian/models/journey.dart';
import 'package:commute_guardian/services/arrival_estimate.dart';
import 'package:commute_guardian/services/ride_card.dart';
import 'package:commute_guardian/services/ride_numbers.dart';
import 'package:commute_guardian/services/route_legs.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The lock screen card. What the two phones draw cannot be tested here, so
/// this pins what they are told, and the few lines on their side that would
/// fail without a word.
void main() {
  late StationRepository stations;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    stations = await StationRepository.load();
  });

  Map<String, Object?> card(
    Journey journey, {
    int reached = 1,
    bool atStation = false,
    RideTiming timing = noTiming,
    RideTimes times = RideTimes.none,
    bool wake = true,
  }) => RideCard.of(
    words: (title: 'a', text: 'b'),
    chain: journey.chain,
    language: AppLanguage.english,
    reachedIndex: reached,
    atStation: atStation,
    timing: timing,
    times: times,
    legs: routeLegs([for (final s in journey.chain) s.id], stations.linesById),
    bells: wake
        ? wakeStations(journey.chain, {
            for (final c in journey.interchanges) c.stationId,
          }, reached)
        : const {},
    waking: false,
    buttons: 0,
  );

  Journey plan(String from, String to) =>
      stations.planner.plan(originId: from, destinationId: to);

  test('EVERY RIDE ON THE NETWORK MAKES A CARD AT EVERY STATION', () {
    // It is built inside the service, where an exception ends the watching and
    // says nothing.
    for (final (from, to) in [
      ('dahanu_road', 'churchgate'),
      ('ghansoli', 'csmt'),
      ('kalyan', 'thakurli'),
      ('kalyan', 'chembur'),
    ]) {
      final journey = plan(from, to);
      for (var i = -1; i <= journey.chain.length; i++) {
        for (final at in [true, false]) {
          final map = card(journey, reached: i, atStation: at);
          final place = map['place']! as double;
          expect(place, inInclusiveRange(0, journey.chain.length - 1));
          expect(
            (map['dark']! as String).split(','),
            hasLength(journey.chain.length - 1),
          );
          expect(map['station'], isNotEmpty);
        }
      }
    }
  });

  test('the bell is at the station before, and gone with the alarm', () {
    final journey = plan('thane', 'kalyan');
    final last = journey.chain.length - 1;
    expect(card(journey)['bell'], last - 1);
    expect(card(journey, wake: false)['bell'], -1);
    expect(card(journey, reached: last - 1)['bell'], -1);
  });

  test('a ride with a change has both colours, and the nearer bell first', () {
    final journey = plan('ghansoli', 'dadar');
    final map = card(journey, reached: 0);
    expect((map['dark']! as String).split(',').toSet(), hasLength(2));
    final change = journey.chain.indexWhere(
      (s) => s.id == journey.interchanges.first.stationId,
    );
    expect(map['bell'], change - 1);
  });

  test('a small movement draws nothing again, a quarter of a leg does', () {
    final journey = plan('thane', 'kalyan');
    final full = kmToStop(journey.chain, 1, RideTimes.none);
    final next = kmToStop(journey.chain, 2, RideTimes.none);
    Map<String, Object?> at(double part) =>
        card(journey, times: RideTimes(kmLeft: full - (full - next) * part));
    expect(mapEquals(at(0.30), at(0.40)), isTrue);
    expect(mapEquals(at(0.30), at(0.55)), isFalse);
    expect(at(0.55)['place'], 1.5);
  });

  test('no minutes beside a train that stands', () {
    final journey = plan('thane', 'kalyan');
    const timing = (arrival: null, nextMinutes: 3, held: false);
    expect(card(journey, timing: timing)['minutes'], 3);
    expect(card(journey, timing: timing, atStation: true)['minutes'], isNull);
  });

  test('a phone with no card, or one that fails, is not an error', () async {
    const channel = MethodChannel('commute_guardian/ride_card');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    expect(await RideCard.show({}), CardDrawn.no);
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'x'),
    );
    expect(await RideCard.show({}), CardDrawn.no);
    messenger.setMockMethodCallHandler(channel, (_) async => 'gone');
    expect(await RideCard.show({}), CardDrawn.gone);
    messenger.setMockMethodCallHandler(channel, null);
    await RideCard.end();
  });

  group('THE PHONES\' SIDE', () {
    String read(String path) =>
        File(path).readAsStringSync().replaceAll('\r\n', '\n');

    test('Android never draws over a missing alarm button', () {
      final kotlin = read(
        'android/app/src/main/kotlin/com/ballshank/commute_guardian/'
        'RideCard.kt',
      );
      final check = kotlin.indexOf('if (buttons != (card["buttons"]');
      final draw = kotlin.indexOf('draw(context, manager, showing, card)');
      expect(check, greaterThan(-1));
      expect(draw, greaterThan(check));
      expect(
        read('android/app/src/main/AndroidManifest.xml'),
        allOf(
          contains('android:name=".App"'),
          contains('POST_PROMOTED_NOTIFICATIONS'),
        ),
      );
    });

    test('the iPhone card is in the app, and before the thin step', () {
      final project = read('ios/Runner.xcodeproj/project.pbxproj');
      final embed = project.indexOf(
        '/* Embed Foundation Extensions */,\n'
        '\t\t\t\t3B06AD1E1E4923F5004D2608 /* Thin Binary */',
      );
      expect(embed, greaterThan(-1), reason: 'Xcode sees a cycle otherwise');
      expect(
        read('ios/Runner/Info.plist'),
        contains('<key>NSSupportsLiveActivities</key>\n\t<true/>'),
      );
      expect(
        'registerRideCardChannel(with:'.allMatches(
          read('ios/Runner/AppDelegate.swift'),
        ),
        hasLength(2),
        reason: 'the ride runs in its own engine',
      );
    });

    test('and it reads every value it is sent', () {
      final swift = read('ios/Runner/RideCardActivity.swift');
      for (final key in card(plan('thane', 'kalyan')).keys) {
        if (key == 'buttons') continue;
        expect(swift, contains('"$key"'));
      }
    });
  });
}
