import 'package:commute_guardian/state/ride_speed.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DateTime now() => DateTime.now();

  group('the notifier', () {
    test('THE MAXIMUM ONLY RISES, and never from a null', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(rideSpeedProvider.notifier);

      notifier.applyFix(40, now());
      notifier.applyFix(107.6, now());
      notifier.applyFix(60, now());
      expect(container.read(rideSpeedProvider).maxKmh, 107.6);

      notifier.applyFix(null, now());
      expect(
        container.read(rideSpeedProvider).maxKmh,
        107.6,
        reason: 'losing the signal must not erase the ride',
      );
      expect(container.read(rideSpeedProvider).kmh, isNull);
    });

    test('JITTER ON A STATIONARY PHONE IS NOT A RIDE RECORD', () {
      // The first build of this screen sat on a desk that had not moved all
      // evening and reported "Fastest this ride 2 km/h". Android returns a real
      // speed rather than a -1 sentinel, and a stationary GPS wanders.
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(rideSpeedProvider.notifier);

      notifier.applyFix(2, now());
      expect(container.read(rideSpeedProvider).maxKmh, isNull);
      // And the LIVE number still tells the truth, whatever it is.
      expect(container.read(rideSpeedProvider).kmh, 2);

      notifier.applyFix(64, now());
      expect(container.read(rideSpeedProvider).maxKmh, 64);
    });

    test('A NEW RIDE STARTS AT NOTHING', () {
      // Carrying yesterday's 107 into today is the same class of bug as a new
      // ride inheriting the last one's progress index.
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(rideSpeedProvider.notifier);

      notifier.applyFix(107.6, now());
      notifier.reset();

      expect(container.read(rideSpeedProvider).maxKmh, isNull);
      expect(container.read(rideSpeedProvider).kmh, isNull);
    });
  });
}
