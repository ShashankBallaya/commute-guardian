import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// WHAT THE WAKE ALARM MAY NOT DEPEND ON.
///
/// `GeofenceChainService` reaches plugins on construction and cannot be built
/// under the test binding, so these read its source. Each one is a way a ride
/// could lose its alarm in silence, found by reading the code on 29 Dec 2026:
/// the alarm is the last engine on both the fix path and the tick path, so
/// anything that threw ahead of it silenced it.
void main() {
  final code = File(
    'lib/services/geofence_chain_service.dart',
  ).readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');

  /// From [start] to the next line that closes a class member.
  String member(String start) {
    final from = code.indexOf(start);
    expect(from, isNonNegative, reason: '$start is gone, fix this test');
    return code.substring(from, code.indexOf('\n  }\n', from));
  }

  /// Every engine call in [body] must sit inside a guard of its own.
  void expectGuarded(String body) {
    const engines = [
      '_rideProgress?.onFix(',
      '_wakeEscalation?.',
      '_rideHealth?.',
      '_windDown?.on',
      '_rideTimeout?.',
      '_pocketPulse?.',
    ];
    for (final engine in engines) {
      for (final call in engine.allMatches(body)) {
        final before = body.substring(0, call.start);
        final guard = before.lastIndexOf('_guard(');
        final closed = before.lastIndexOf('\n    );\n');
        // `isAsking` and `isLadderLive` are plain getters.
        if (body.startsWith('_wakeEscalation?.is', call.start)) continue;
        expect(
          guard > closed && guard >= 0,
          isTrue,
          reason:
              '$engine runs bare: '
              '${body.substring(call.start).split('\n').first}',
        );
      }
    }
  }

  test('ONE ENGINE FAILING ON A FIX leaves the others running', () {
    expectGuarded(member('Future<void> _onRawLocation('));
  });

  test('and on a tick', () => expectGuarded(member('void onTick(')));

  test('the check itself can fail', () {
    expect(
      () => expectGuarded('  void onTick() {\n    _windDown?.onTick(now);'),
      throwsA(isA<TestFailure>()),
    );
  });

  test('A FULL PHONE STILL GETS ITS ALARM: the log write is caught', () {
    final log = member('void _log(String message)');
    expect(log.indexOf('try {'), lessThan(log.indexOf('writeAsStringSync')));
    expect(log, contains('on FileSystemException'));
    expect(log.indexOf('try {'), isNonNegative);
  });

  test('NO SOUND SETUP CAN STOP THE RIDE FROM WATCHING THE LINE', () {
    final start = code.substring(
      code.indexOf('Future<void> start('),
      code.indexOf('await _openLocation();'),
    );
    for (final call in ['_configureAudio', '_tts.setLanguage', '_openClips']) {
      final at = start.indexOf(call);
      expect(at, isNonNegative);
      expect(start.lastIndexOf('_step(', at), greaterThan(at - 120));
    }
  });

  test(
    'a route that cannot be planned ends the ride, never half-starts it',
    () {
      final from = code.indexOf("_log('Cannot plan");
      expect(
        code.substring(from, code.indexOf('return;', from)),
        contains('onAutoOff?.call()'),
      );
    },
  );

  test('an alarm that a call moved to vibration holds the four-hour end', () {
    expect(
      member('void onTick('),
      contains('wakeLadderLive: _wakeEscalation?.isAsking ?? false'),
    );
  });

  test('a stream that fails asks to be opened again', () {
    expect(member('void _onRawLocationError('), contains('onTrouble('));
    expect(member('Future<void> _onRawLocation('), contains('.onFix()'));
    expect(member('void onTick('), contains('_reopenLocation()'));
  });

  test('ANDROID SUSPENDS THE ALARM FOR A CALL THE PHONE CONFIRMED, only', () {
    final heard = member('void _onAndroidAudioInterruption(');
    expect(heard, isNot(contains('_inRealCall')));
    expect(heard, isNot(contains('_syncWakeSuspension')));
    expect(member('Future<void> _readCallMode('), contains('_inRealCall ='));
  });

  test(
    'ENDING A RIDE DROPS A CHECK-IN THAT IS STILL WAITING, before goodbye',
    () {
      final stop = member('Future<void> stop({required String reason})');
      expect(stop.indexOf('_takeHeldCheckIn()'), isNonNegative);
      expect(
        stop.indexOf('_takeHeldCheckIn()'),
        lessThan(stop.indexOf('FixedLine.farewell')),
      );
    },
  );
}
