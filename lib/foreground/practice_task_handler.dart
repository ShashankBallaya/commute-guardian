import 'dart:async';

import 'package:audioplayers/audioplayers.dart' as ap;
import 'package:fl_location/fl_location.dart' as fl;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../services/practice_sounds.dart';

/// Entry point for the locked-phone test. Top level, per the plugin's contract.
@pragma('vm:entry-point')
void practiceTaskStartCallback() {
  FlutterForegroundTask.setTaskHandler(PracticeTaskHandler());
}

/// True while the service that is running is the practice, not a ride. Every
/// reader of "is a ride running" goes through `RideServiceClient.isRunning`,
/// which checks it, so a practice can never open Travel Mode.
const practiceRunningKey = 'practice_running';

const practiceGo = 'practice:go';
const practiceHold = 'practice:hold';

/// What the service says back, under the key `practice`.
const practiceReady = 'ready';
const practiceSpoken = 'spoken';
const practiceFailed = 'failed';

/// Speaks one station while the phone is locked, so a rider finds out at home
/// whether this phone lets us.
///
/// THE SAME KIND OF SERVICE AS A RIDE, WITH THE SAME LOCATION STREAM OPEN. That
/// is the whole value of the test: a sound played from the app's own screen
/// would pass on a phone that silences every ride.
///
/// It keeps nothing, writes no ride and never reads one.
class PracticeTaskHandler extends TaskHandler {
  /// From the phone being locked to the station being spoken.
  static const wait = Duration(seconds: 30);

  /// Between the first time the station is spoken and the second. Once was two
  /// seconds of sound in a pocket, and it was missed on the first real try
  /// (3T, 30 Dec 2026).
  static const again = Duration(seconds: 2);

  /// A practice somebody walked away from ends by itself.
  static const longest = Duration(minutes: 4);

  StreamSubscription<fl.Location>? _location;
  Timer? _speak;
  Timer? _giveUp;

  /// Which lock this is. The phone being opened ends that lock's turn, so the
  /// second time is never spoken over the question about the first.
  int _turn = 0;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // Brought back by the phone after it was killed: the screen that asked for
    // this is gone.
    if (starter != TaskStarter.developer) {
      await FlutterForegroundTask.stopService();
      return;
    }
    _giveUp = Timer(longest, FlutterForegroundTask.stopService);
    try {
      _location = fl.FlLocation.getLocationStream(
        accuracy: fl.LocationAccuracy.navigation,
        interval: 1000,
      ).listen((_) {}, onError: (Object _) {});
    } catch (_) {
      // The sound is what is being tested. It goes ahead without a position.
    }
    _say(practiceReady);
  }

  @override
  void onReceiveData(Object data) {
    switch (data) {
      case practiceGo:
        _speak?.cancel();
        final turn = ++_turn;
        _speak = Timer(wait, () => _speakStation(turn));
      case practiceHold:
        _speak?.cancel();
        _turn++;
    }
  }

  Future<void> _speakStation(int turn) async {
    final player = ap.AudioPlayer();
    var spoken = false;
    try {
      await playPractice(player, PracticeSound.diva);
      // Said after the FIRST time: a rider who heard it and opened the phone
      // at once was not too soon.
      spoken = true;
      _say(practiceSpoken);
      await Future<void>.delayed(again);
      if (turn == _turn) await playPractice(player, PracticeSound.diva);
    } catch (_) {
      if (!spoken) _say(practiceFailed);
    } finally {
      unawaited(player.release());
    }
  }

  void _say(String state) =>
      FlutterForegroundTask.sendDataToMain({'practice': state});

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _speak?.cancel();
    _giveUp?.cancel();
    await _location?.cancel();
  }
}
