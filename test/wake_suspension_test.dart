import 'dart:io';

import 'package:commute_guardian/data/station_repository.dart';
import 'package:commute_guardian/services/ride_progress.dart';
import 'package:commute_guardian/services/wake_escalation.dart';
import 'package:commute_guardian/services/wake_suspension.dart';
import 'package:flutter_test/flutter_test.dart';

/// Who may silence the wake ladder, and who may bring it back.
///
/// THE BUG THIS EXISTS TO PREVENT was found while building the rider's wake
/// toggle on 12 Aug 2026, before it shipped. A real call and the toggle both
/// suspend through `WakeEscalation.onCallStateChanged`, which is the right
/// mechanism for both. Wired naively they share one flag, and then a call
/// ENDING while the rider had the alarm switched off resumes the ladder and
/// re-arms an alarm they deliberately turned off: the silent-alarm failure in
/// reverse, an alarm nobody asked for, on a rider who is awake.
///
/// `GeofenceChainService` reaches plugins on construction and cannot be built
/// under the test binding, which is exactly why this rule was lifted out of it.
void main() {
  late WakeSuspension gate;
  setUp(() => gate = WakeSuspension());

  group('WHO MAY SILENCE THE ALARM, AND WHO MAY BRING IT BACK', () {
    test('a call suspends an armed alarm, and its end resumes it', () {
      expect(
        gate.update(inRealCall: true, wakeEnabled: true)!.suspended,
        isTrue,
      );
      expect(
        gate.update(inRealCall: false, wakeEnabled: true)!.suspended,
        isFalse,
      );
    });

    test('nothing is said twice', () {
      expect(gate.update(inRealCall: false, wakeEnabled: true), isNull);
      gate.update(inRealCall: true, wakeEnabled: true);
      expect(gate.update(inRealCall: true, wakeEnabled: true), isNull);
    });

    test('A CALL ENDING DOES NOT RE-ARM AN ALARM THE RIDER SWITCHED OFF', () {
      gate
        ..update(inRealCall: false, wakeEnabled: false)
        ..update(inRealCall: true, wakeEnabled: false);
      expect(
        gate.update(inRealCall: false, wakeEnabled: false),
        isNull,
        reason: 'only the rider turns it back on',
      );
    });

    test('re-arming mid-call stays silent until the call ends', () {
      gate.update(inRealCall: true, wakeEnabled: false);
      final change = gate.update(inRealCall: true, wakeEnabled: true)!;
      expect(change.suspended, isTrue);
      expect(change.byRider, isFalse, reason: 'the call holds it now');
    });
  });

  group('WHO IS OWED A REPORT', () {
    test('A RIDER WHOSE CALL HAS JUST ENDED, which is when it is asked', () {
      // Read off the inputs at that moment until 29 Dec 2026, when the call is
      // already over, so the answer was always no.
      gate.update(inRealCall: true, wakeEnabled: true);
      expect(
        gate.update(inRealCall: false, wakeEnabled: true)!.catchUp,
        isTrue,
      );
    });

    test('nobody who switched their own alarm off', () {
      gate.update(inRealCall: false, wakeEnabled: false);
      expect(
        gate.update(inRealCall: false, wakeEnabled: true)!.catchUp,
        isFalse,
      );
    });
  });

  /// The gate and the engine together, wired as the service wires them. Each
  /// half was right by itself and the two together lost the alarm.
  group('ON A RIDE', () {
    final repo = StationRepository.parse(
      File(StationRepository.assetPath).readAsStringSync(),
    );
    final t0 = DateTime(2026, 12, 29, 9);
    DateTime at(int s) => t0.add(Duration(seconds: s));
    late WakeEscalation wake;
    setUp(
      () => wake = WakeEscalation.forJourney(
        repo.planner.plan(originId: 'kalyan', destinationId: 'thane'),
      ),
    );

    List<WakeAction> set(int s, {bool call = false, bool on = true}) {
      final change = gate.update(inRealCall: call, wakeEnabled: on);
      if (change == null) return const [];
      return wake.onCallStateChanged(
        inCall: change.suspended,
        now: at(s),
        catchUp: change.catchUp,
        byRider: change.byRider,
      );
    }

    void reach(String id, int s) => wake.onStationEvent(
      Announcement(stationId: id, kind: AnnouncementKind.arrival, text: id),
      at(s),
    );

    test('THE STOP GOES BY DURING A CALL: the alarm sounds at hang-up', () {
      set(0, call: true);
      reach('kalwa', 10);
      reach('thane', 60);
      final out = set(90);
      expect(out.whereType<Tone>(), isNotEmpty);
      expect(wake.isLadderLive, isTrue);
    });

    test('the station before it goes by during a call: it starts then', () {
      set(0, call: true);
      reach('kalwa', 10);
      expect(set(30).whereType<Speak>().single.text, contains('Kalwa'));
      expect(wake.isLadderLive, isTrue);
    });

    test('SWITCHED OFF STAYS OFF, for the whole ride', () {
      set(0, on: false);
      reach('kalwa', 10);
      for (var s = 15; s < 1800; s += 5) {
        expect(wake.onTick(at(s)), isEmpty);
      }
    });

    test('switched off DURING a call, it does not come back by itself', () {
      set(0, call: true);
      set(20, call: true, on: false);
      set(40, on: false);
      reach('kalwa', 50);
      for (var s = 50; s < 1800; s += 5) {
        expect(wake.onTick(at(s)), isEmpty);
      }
    });

    test('switching a ringing alarm off stops it without a buzz', () {
      reach('kalwa', 0);
      expect(wake.isLadderLive, isTrue);
      expect(set(5, on: false).whereType<Vibrate>(), isEmpty);
      expect(wake.isAsking, isFalse);
      expect(wake.onTick(at(60)), isEmpty);
    });

    test('BUT A CALL STILL MOVES IT TO VIBRATION, and never ends it', () {
      reach('kalwa', 0);
      expect(set(5, call: true).whereType<Vibrate>(), isNotEmpty);
      expect(wake.isAsking, isTrue);
      expect(wake.onTick(at(60)).whereType<Vibrate>(), isNotEmpty);
    });
  });
}
