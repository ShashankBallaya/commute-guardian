import 'package:commute_guardian/services/location_recovery.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opening the location stream again on a ride that stopped getting fixes.
void main() {
  final t0 = DateTime(2026, 12, 29, 9);
  DateTime at(int s) => t0.add(Duration(seconds: s));

  /// Ticks every 5 s, the service's own cadence, and lists when it asked.
  List<int> attempts(LocationRecovery r, int from, int to) => [
    for (var s = from; s <= to; s += 5)
      if (r.onTick(at(s))) s,
  ];

  test('LOCATION OFF AT START: it tries again, further apart each time', () {
    expect(attempts(LocationRecovery(), 0, 900), [60, 180, 420, 660, 900]);
  });

  test('SWITCHED OFF, it keeps asking, so switching on works at once', () {
    final r = LocationRecovery();
    final asked = <int>[];
    for (var s = 0; s <= 80; s += 5) {
      if (!r.onTick(at(s))) continue;
      asked.add(s);
      if (s < 75) r.onSwitchedOff();
    }
    expect(asked, [60, 65, 70, 75]);
  });

  test('A TUNNEL IS LEFT ALONE, however long it lasts', () {
    final r = LocationRecovery();
    expect(attempts(r, 0, 20), isEmpty);
    r.onFix();
    expect(attempts(r, 25, 3600), isEmpty);
  });

  test('a stream that ends mid-ride is opened again after 30 s', () {
    final r = LocationRecovery()
      ..onTick(t0)
      ..onFix()
      ..onTrouble(at(100));
    expect(attempts(r, 100, 200), [130, 190]);
  });

  test('errors that keep coming do not push the rescue away', () {
    final r = LocationRecovery()
      ..onTick(t0)
      ..onFix();
    final asked = <int>[];
    for (var s = 100; s <= 140; s += 5) {
      r.onTrouble(at(s));
      if (r.onTick(at(s))) asked.add(s);
    }
    expect(asked, [130]);
  });

  test('an error the stream recovered from by itself asks for nothing', () {
    final r = LocationRecovery()
      ..onTick(t0)
      ..onTrouble(at(10))
      ..onFix();
    expect(attempts(r, 15, 600), isEmpty);
  });
}
