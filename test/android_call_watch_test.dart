import 'package:commute_guardian/services/android_call_watch.dart';
import 'package:flutter_test/flutter_test.dart';

/// An interruption asks, the phone's mode answers.
void main() {
  final t0 = DateTime(2026, 12, 29, 9);
  DateTime at(int s) => t0.add(Duration(seconds: s));

  test('MUSIC STARTED BY THE RIDER IS NOT A CALL', () {
    final w = AndroidCallWatch()..onInterruption(begin: true, now: t0);
    for (var s = 0; s <= 60; s += 5) {
      expect(w.onReading(false, at(s)), isNull);
    }
    expect(w.inCall, isFalse);
    expect(w.wantsReading(at(60)), isFalse, reason: 'it stops asking');
  });

  test('a ringing phone is, even when the mode follows a moment later', () {
    final w = AndroidCallWatch()..onInterruption(begin: true, now: t0);
    expect(w.onReading(false, t0), isNull);
    expect(w.onReading(true, at(5)), isTrue);
  });

  test('A CALL ENDS WITHOUT AN END EVENT, off the mode alone', () {
    final w = AndroidCallWatch()..onInterruption(begin: true, now: t0);
    expect(w.onReading(true, t0), isTrue);
    expect(w.wantsReading(at(600)), isTrue);
    expect(w.onReading(true, at(600)), isNull);
    expect(w.onReading(false, at(605)), isFalse);
    expect(w.inCall, isFalse);
  });

  test('a phone that will not say its mode never silences the alarm', () {
    final w = AndroidCallWatch()..onInterruption(begin: true, now: t0);
    expect(w.onReading(null, t0), isNull);
    expect(w.inCall, isFalse);
  });

  test('and an end is believed when the mode cannot be read', () {
    final w = AndroidCallWatch()..onInterruption(begin: true, now: t0);
    w.onReading(true, t0);
    expect(w.onReading(null, at(5)), isNull);
    w.onInterruption(begin: false, now: at(9));
    expect(w.onReading(null, at(9)), isFalse);
  });
}
