/// Whether an Android audio interruption is really a phone call.
///
/// Android has no CallKit here, so losing audio focus was READ as a call, and
/// it is raised by plenty that is not one: the rider starting music, a video,
/// a navigation prompt. Two holes came out of that (29 Dec 2026):
///
///   - Music started while the app was speaking silenced the alarm for three
///     minutes, because the loss is permanent and no end ever comes for it.
///   - A real call often got no end either: we hand focus back when the
///     sentence is over, and Android tells nothing to an app without it.
///
/// So the interruption only ASKS, and the phone's own audio mode answers. It is
/// ringing, in a call or in an internet call, or it is not, and reading it
/// needs no permission.
class AndroidCallWatch {
  /// The mode can change a moment after focus does, so a fresh interruption is
  /// asked about for this long before it is written off as not a call.
  static const askFor = Duration(seconds: 12);

  bool _inCall = false;
  bool _endSeen = false;
  DateTime? _askUntil;

  bool get inCall => _inCall;

  /// Focus was lost ([begin]) or came back. Decides nothing by itself.
  void onInterruption({required bool begin, required DateTime now}) {
    if (begin) {
      _endSeen = false;
      _askUntil = now.add(askFor);
    } else {
      _endSeen = true;
      _askUntil = null;
    }
  }

  /// Whether the mode is worth reading now.
  bool wantsReading(DateTime now) {
    if (_inCall) return true;
    final until = _askUntil;
    return until != null && now.isBefore(until);
  }

  /// One reading of the phone's mode, null when it could not be read. Returns
  /// the new call state when it changed, null when it did not.
  ///
  /// AN UNREADABLE MODE NEVER STARTS A CALL. A loud alarm during a call costs
  /// an awake rider one tap; a silent one costs a sleeping rider their stop.
  bool? onReading(bool? callMode, DateTime now) {
    if (_inCall) {
      if (callMode == true || (callMode == null && !_endSeen)) return null;
      return _inCall = false;
    }
    if (callMode != true || !wantsReading(now)) return null;
    _askUntil = null;
    return _inCall = true;
  }
}
