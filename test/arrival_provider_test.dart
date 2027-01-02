import 'package:commute_guardian/services/arrival_estimate.dart';
import 'package:commute_guardian/services/ride_service_client.dart';
import 'package:commute_guardian/state/ride_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_ride_service_client.dart';

void main() {
  test('minutes to a station go when that station is reached', () async {
    final service = FakeRideServiceClient(running: true);
    final container = ProviderContainer(
      overrides: [rideServiceClientProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
    container.listen(arrivalProvider, (_, _) {});
    Future<RideTiming> after(ServiceEvent event) async {
      service.emit(event);
      await pumpEventQueue();
      return container.read(arrivalProvider);
    }

    const one = (arrival: (from: 9, to: 13), nextMinutes: 1, held: false);
    await after(const RideProgressed(0));
    expect(await after(const ArrivalEstimated(one)), one);
    // Reaching Thakurli: one minute to it says nothing about Dombivli.
    final reached = await after(const RideProgressed(1, atStation: true));
    expect(reached.nextMinutes, isNull);
    expect(reached.arrival, one.arrival);
    // Pulling out of the same station keeps what is known by then.
    await after(const ArrivalEstimated(one));
    expect((await after(const RideProgressed(1))).nextMinutes, 1);
  });
}
