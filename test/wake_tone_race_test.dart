import 'dart:async';

import 'package:commute_guardian/services/wake_alert_output.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Android tone, answered while it is still starting.
///
/// Starting a player is several calls into the phone. An ack that landed
/// between them stopped a player that had not begun, and the tone then played
/// on with no ladder behind it and nothing left that could end it.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const player = MethodChannel('xyz.luan/audioplayers');
  const global = MethodChannel('xyz.luan/audioplayers.global');

  late List<String> calls;
  late Completer<void> gate;
  late List<String> log;
  late WakeAlertOutput output;

  setUp(() {
    calls = [];
    gate = Completer<void>();
    log = [];
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(global, (_) async => null);
    messenger.setMockMethodCallHandler(player, (call) async {
      calls.add(call.method);
      if (call.method == 'setAudioContext') await gate.future;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(player, null);
      messenger.setMockMethodCallHandler(global, null);
    });
    output = WakeAlertOutput(log: log.add);
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  test('AN ANSWER WHILE THE TONE IS STARTING LEAVES SILENCE', () async {
    unawaited(output.ensureToneAt(0.3));
    await settle();
    unawaited(output.stopTone());
    await settle();
    gate.complete();
    await settle();
    expect(calls, isNot(contains('setSourceUrl')), reason: '$log');
    expect(calls, isNot(contains('resume')));
    expect(log.single, contains('answered first'));
  });

  test('two asks while it is starting make one tone', () async {
    unawaited(output.ensureToneAt(0.3));
    unawaited(output.ensureToneAt(0.6));
    await settle();
    expect(calls.where((c) => c == 'setAudioContext'), hasLength(1));
    gate.complete();
    await settle();
  });
}
