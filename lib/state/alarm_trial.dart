import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/ride_service_client.dart';
import '../services/wake_alert_output.dart';
import '../services/wake_escalation.dart';
import 'ride_providers.dart';

/// "Try the alarm" in Settings: the real alarm sound, at the real steps, for a
/// few seconds, so a rider hears what will wake them before they trust it.
///
/// THE REAL OUTPUT, NOT A SAMPLE OF IT. Same player, same stream, same volumes
/// and same vibration as a ladder, because a trial that sounded different would
/// answer the wrong question.
///
/// It ends by itself, on Stop, and when Settings closes. It never runs during a
/// ride: the host does not offer it then, so it can never touch the volume or
/// the audio session of a live alarm.
class AlarmTrial extends AutoDisposeNotifier<bool> {
  static const stepLength = Duration(seconds: 4);

  Timer? _next;

  /// Goes up on every start and stop, so a start that is still waiting for the
  /// phone finds out that the rider has already pressed Stop.
  int _turn = 0;

  /// One at a time and in order. Raising the volume can take two seconds, and
  /// a Stop that overtook it would leave the phone loud.
  Future<void> _work = Future<void>.value();

  double? _volumeBefore;
  late WakeAlertOutput _output;

  @override
  bool build() {
    final client = ref.watch(rideServiceClientProvider);
    _output = WakeAlertOutput(
      log: (_) {},
      onIosToneCommand: Platform.isAndroid
          ? null
          : (command, volume) =>
                unawaited(client.sendNativeTone(command, volume)),
      onIosVibrate: () => unawaited(client.sendNativeVibrate()),
    );
    ref.onDispose(() {
      _turn++;
      _next?.cancel();
      _queue(() async {
        await _silence(client);
        await _output.dispose();
      });
    });
    return false;
  }

  void start() {
    if (state) return;
    state = true;
    final turn = ++_turn;
    final client = ref.read(rideServiceClientProvider);
    _queue(() async {
      if (turn != _turn) return;
      _volumeBefore ??= await client.raiseAlarmVolume();
      if (turn != _turn) return;
      await client.setMediaSession(true);
      _step(turn, 0);
    });
  }

  void stop() {
    if (!state) return;
    state = false;
    _turn++;
    _next?.cancel();
    final client = ref.read(rideServiceClientProvider);
    _queue(() => _silence(client));
  }

  void _step(int turn, int rung) {
    if (turn != _turn) return;
    if (rung >= WakeEscalation.rungVolumes.length) {
      stop();
      return;
    }
    unawaited(_output.ensureToneAt(WakeEscalation.rungVolumes[rung]));
    unawaited(_output.vibrate());
    _next = Timer(stepLength, () => _step(turn, rung + 1));
  }

  Future<void> _silence(RideServiceClient client) async {
    await _output.stopTone();
    await client.setMediaSession(false);
    final before = _volumeBefore;
    _volumeBefore = null;
    if (before != null) await client.restoreAlarmVolume(before);
  }

  void _queue(Future<void> Function() work) {
    _work = _work.then((_) => work()).catchError((Object _) {
      // The phone refused one step. The next Stop still runs.
    });
  }
}

final alarmTrialProvider = AutoDisposeNotifierProvider<AlarmTrial, bool>(
  AlarmTrial.new,
);
