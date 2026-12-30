/// When to open the location stream again, on a ride whose fixes have stopped.
///
/// The service opened the stream once, at Start, and only logged what went
/// wrong with it afterwards. Two ways to lose a whole ride came out of that,
/// both read in the plugin source on 29 Dec 2026:
///
///   - Android with location switched OFF at Start never delivers a fix, even
///     after the rider switches it on. The plugin gives up on the request.
///   - A stream that errors or ends has nobody listening for the next fix.
///
/// A BLACKOUT IS NOT ONE OF THEM. Every ride near the Parsik tunnel loses its
/// fixes for minutes and gets them back unaided, and opening the stream again
/// mid-tunnel throws away the search in progress. So silence alone, once a fix
/// has arrived, never asks for anything here.
class LocationRecovery {
  /// How long a stream that never gave one fix may stay quiet.
  static const firstFixWait = Duration(seconds: 60);

  /// How long after an error or an end, when no fix has followed it.
  static const troubleWait = Duration(seconds: 30);

  /// The longest wait between two attempts. Each attempt doubles the last.
  static const longestWait = Duration(minutes: 4);

  DateTime? _watchingSince;
  DateTime? _troubleAt;
  DateTime? _lastAttemptAt;
  bool _everFixed = false;
  int _attempts = 0;

  /// Any raw fix, however poor. The stream is alive, which is the whole
  /// question here; whether a fix is usable is RideHealth's.
  void onFix() {
    _everFixed = true;
    _troubleAt = null;
    _lastAttemptAt = null;
    _attempts = 0;
  }

  /// The stream reported an error, or ended. The FIRST one starts the clock:
  /// a stream that errors every second must not push its own rescue away.
  void onTrouble(DateTime now) => _troubleAt ??= now;

  /// The attempt was not made, because location is switched off on the phone
  /// and opening the stream could only fail. It costs no attempt, so the ask
  /// is repeated on every tick and the ride starts working within seconds of
  /// the rider switching location on.
  void onSwitchedOff() {
    _attempts = 0;
    _lastAttemptAt = null;
  }

  /// One service tick. True means open the stream again now.
  bool onTick(DateTime now) {
    final watchingSince = _watchingSince ??= now;
    final trouble = _troubleAt;
    if (trouble == null && _everFixed) return false;

    final base = trouble == null ? firstFixWait : troubleWait;
    var wait = base * (1 << (_attempts > 4 ? 4 : _attempts));
    if (wait > longestWait) wait = longestWait;
    if (now.difference(_lastAttemptAt ?? trouble ?? watchingSince) < wait) {
      return false;
    }
    _attempts++;
    _lastAttemptAt = now;
    return true;
  }
}
