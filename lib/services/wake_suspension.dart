/// Who is allowed to silence the wake ladder, and who is allowed to bring it
/// back.
///
/// TWO INPUTS SHARE ONE MECHANISM, which is why this exists as a type rather
/// than as two lines inside the service. A real call and the rider's own wake
/// toggle both suspend through `WakeEscalation.onCallStateChanged`, and that is
/// the right mechanism for both: silent, but not deaf, still tracking what the
/// train passes, re-orienting on the way back.
///
/// Wired naively they share one flag, and then a call ENDING while the rider
/// had the alarm switched off would resume the ladder and re-arm an alarm they
/// deliberately turned off. That is the silent-alarm failure in reverse: an
/// alarm nobody asked for, on a rider who is awake and now trusts the app less.
///
/// It lives in its own file because `GeofenceChainService` cannot be built in a
/// test (it reaches plugins on construction), and this is the half worth
/// testing. See `wake_suspension_test.dart` for the truth table.
///
/// IT REMEMBERS, since 29 Dec 2026, because two answers need the state before:
///
///   - WHO IS OWED A REPORT on the way back. It used to be read off the inputs
///     at that moment, and at that moment a call that has just ended is no
///     longer a call, so every hang-up came back with "no report" and a stop
///     that went by during the call was never mentioned and never alarmed.
///   - WHETHER THE LADDER MAY RESUME BY ITSELF. It does so three minutes into
///     a call, for the end event that never comes. A rider who switched the
///     alarm off got it back the same way, three minutes later.
class WakeSuspension {
  bool _inRealCall = false;
  bool _wakeEnabled = true;

  /// The inputs as they are now. Returns what to tell the engine, or null when
  /// nothing about the ladder changes.
  ///
  /// EITHER input suspends; only agreement resumes.
  WakeSuspensionChange? update({
    required bool inRealCall,
    required bool wakeEnabled,
  }) {
    final wasSuspended = _inRealCall || !_wakeEnabled;
    final wasEnabled = _wakeEnabled;
    _inRealCall = inRealCall;
    _wakeEnabled = wakeEnabled;
    final suspended = inRealCall || !wakeEnabled;
    if (suspended == wasSuspended &&
        (!suspended || wakeEnabled == wasEnabled)) {
      return null;
    }
    return WakeSuspensionChange(
      suspended: suspended,
      byRider: suspended && !wakeEnabled,
      catchUp: !suspended && wasEnabled,
    );
  }
}

class WakeSuspensionChange {
  const WakeSuspensionChange({
    required this.suspended,
    required this.byRider,
    required this.catchUp,
  });

  /// Whether the ladder should be silent right now.
  final bool suspended;

  /// The rider's own switch is what holds it silent, so nothing but the rider
  /// may end that: no resume by the clock, and no buzz in its place.
  final bool byRider;

  /// On the way back, whether the rider is owed a report of what they missed.
  ///
  /// TRUE ONLY AFTER A CALL. An interruption happened TO them, so the app owes
  /// them the stations that went by. Switching the alarm off is a decision they
  /// made, and every catch-up line in SpokenCopy opens "While you were on your
  /// call", which would be a lie.
  final bool catchUp;
}
