import 'dart:async';

import 'package:audioplayers/audioplayers.dart' as ap;

import 'duck_audio_context.dart';
import 'player_completion.dart';

/// The recordings a practice ride plays. The ones a real ride uses, from the
/// pack inside the app.
enum PracticeSound {
  kalwa('clips/en-IN/kalwa__approach.m4a'),
  pulse('audio/pulse_chime.wav'),
  wake('clips/en-IN/diva__wake_up_stop.m4a'),
  diva('clips/en-IN/diva__approach.m4a');

  const PracticeSound(this.asset);
  final String asset;
}

final _context = ap.AudioContext(
  android: const ap.AudioContextAndroid(
    isSpeakerphoneOn: false,
    audioMode: ap.AndroidAudioMode.normal,
    stayAwake: false,
    contentType: ap.AndroidContentType.speech,
    // The stream station announcements use, so a muted slider shows up here
    // exactly as it would on a train.
    usageType: ap.AndroidUsageType.assistanceNavigationGuidance,
    audioFocus: ap.AndroidAudioFocus.gainTransientMayDuck,
  ),
  iOS: duckingIosContext,
);

/// Plays one recording to its end on [player]. Throws when it never became
/// sound. A missing "finished" event is not a missing sound.
Future<void> playPractice(ap.AudioPlayer player, PracticeSound sound) async {
  await player.setAudioContext(_context);
  final completed = completionOf(player);
  await player.play(ap.AssetSource(sound.asset));
  await completed.timeout(const Duration(seconds: 8), onTimeout: () {});
}

/// The practice ride's voice on the app's side. A class so a test can stand in
/// for it: no player answers under the test binding.
class PracticeSounds {
  ap.AudioPlayer? _player;

  /// Plays [sound], cutting off the one before it. Completes when it ends, and
  /// never throws: the rider has a Play button for a sound that did not come.
  Future<void> play(PracticeSound sound) async {
    await stop();
    final player = _player = ap.AudioPlayer();
    try {
      await playPractice(player, sound);
    } catch (_) {
      // See above.
    } finally {
      if (identical(_player, player)) {
        _player = null;
        unawaited(player.dispose().catchError((Object _) {}));
      }
    }
  }

  Future<void> stop() async {
    final player = _player;
    _player = null;
    if (player == null) return;
    try {
      await player.dispose();
    } catch (_) {
      // Already gone.
    }
  }
}
