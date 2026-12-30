import 'package:commute_guardian/state/alarm_trial.dart';
import 'package:commute_guardian/state/ride_providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_ride_service_client.dart';

/// "Try the alarm". On a desk `Platform.isAndroid` is false, so this is the
/// iPhone path: the tone is a command, and the fake records it.
void main() {
  late FakeRideServiceClient service;
  late ProviderContainer container;

  Future<void> open(WidgetTester tester) async {
    service = FakeRideServiceClient();
    container = ProviderContainer(
      overrides: [rideServiceClientProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (_, ref, _) {
            ref.watch(alarmTrialProvider);
            return const SizedBox();
          },
        ),
      ),
    );
  }

  List<String> tones() => [
    for (final c in service.commands)
      if (c.startsWith('tone:')) c,
  ];

  testWidgets('it climbs the real steps, then ends by itself', (tester) async {
    await open(tester);
    container.read(alarmTrialProvider.notifier).start();
    await tester.pump();
    expect(container.read(alarmTrialProvider), isTrue);
    for (var i = 0; i < 3; i++) {
      await tester.pump(AlarmTrial.stepLength);
    }
    await tester.pump();
    expect(container.read(alarmTrialProvider), isFalse);
    final heard = tones().join(' ');
    for (final volume in ['0.3', '0.6', '1.0']) {
      expect(heard, contains(volume));
    }
    expect(tones().last, contains('stop'));
    expect(service.commands, contains('setMediaSession:false'));
  });

  testWidgets('Stop silences it at once', (tester) async {
    await open(tester);
    container.read(alarmTrialProvider.notifier).start();
    await tester.pump();
    container.read(alarmTrialProvider.notifier).stop();
    await tester.pump();
    expect(tones().last, contains('stop'));
    final count = tones().length;
    await tester.pump(AlarmTrial.stepLength * 3);
    expect(tones(), hasLength(count));
  });

  testWidgets('leaving Settings silences it', (tester) async {
    await open(tester);
    container.read(alarmTrialProvider.notifier).start();
    await tester.pump();
    // The app's own scope outlives Settings, so only the child goes.
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SizedBox()),
    );
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(tones().last, contains('stop'));
    expect(service.commands.last, isNot(contains('true')));
    await tester.pump(AlarmTrial.stepLength * 3);
    expect(tones().last, contains('stop'));
  });
}
