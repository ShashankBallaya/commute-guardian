import 'package:commute_guardian/services/reported_speed.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  double speed(double speed, double? accuracy, {bool isAndroid = true}) =>
      reportedSpeedMs(
        speed: speed,
        speedAccuracy: accuracy,
        isAndroid: isAndroid,
      );

  test('an Android zero with no accuracy is unknown (31 Dec, Ghansoli)', () {
    expect(speed(0, 0), -1);
    expect(speed(0, null), -1);
  });

  test('a train that satellites saw standing still is at zero', () {
    expect(speed(0, 0.4), 0);
  });

  test('a real speed is never dropped, even with no accuracy', () {
    expect(speed(16.25, 0), 16.25);
    expect(speed(16.25, 1), 16.25);
  });

  test('an iPhone already says -1 itself, so its zero is a real one', () {
    expect(speed(0, -1, isAndroid: false), 0);
    expect(speed(-1, -1, isAndroid: false), -1);
  });
}
