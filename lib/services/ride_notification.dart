import '../models/app_settings.dart';
import '../models/station.dart';
import 'arrival_estimate.dart';

/// What a locked phone says during a ride: the next station and its minutes
/// first, because that is what a rider looks for, and then how far it still is
/// and where the alarm starts.
///
/// The words of the ongoing Travel Mode notification, rebuilt every time the
/// ride's position changes.
///
/// A FREE FUNCTION BECAUSE THE CALL SITE CANNOT BE TESTED, the same reason
/// `alarm_volume_answer.dart` is one. The only caller is inside the foreground
/// service isolate and ends in a `FlutterForegroundTask.updateService` call,
/// which needs a platform. The wording is the part worth pinning, so the
/// wording is what lives here.
///
/// WHAT IT REPLACES. One notification was set at ride start, "Shahad to
/// Karjat", and never touched again, so a locked phone said the same thing at
/// Shahad as it did at Parel a hundred minutes later. The plugin owns this
/// notification on BOTH platforms (iOS since 11 Aug 2026,
/// `IOSNotificationOptions.showNotification`), so this one line is also the
/// iPhone lock screen.
///
/// THE ESTIMATE JOINS IT ONLY WHEN THERE IS ONE, near the rider's stop on a
/// moving train. See `arrival_estimate.dart`. It is a range, it decides
/// nothing, and the alarm never reads it.
({String title, String text}) rideNotification({
  required List<Station> chain,
  required int reachedIndex,
  required bool atStation,
  required AppLanguage language,
  ArrivalRange? arrival,
  int? nextMinutes,
  bool held = false,
  int? wakesAt,
  Set<String> changes = const {},
  Station? carriedTo,
}) {
  // NOTHING HERE MAY THROW. The only caller runs in the foreground service
  // isolate, which has no screen, so an exception is SILENT: the ride stops
  // watching and the rider finds out by missing their stop. Every index below
  // is bounded rather than trusted, including the empty chain that cannot
  // happen and the index one past the end that can, because the arrival fires
  // before teardown finishes.
  if (chain.isEmpty) return (title: '', text: '');
  // CLAMPED AT THE ORIGIN, NOT AT -1, and that decides what the count means.
  // reachedIndex is -1 until the origin's own fence is crossed, and a rider
  // standing on the Kalyan platform is not going to ride TO Kalyan. Counting
  // from the origin makes "stops to go" mean the same thing before boarding
  // as after it.
  final reached = reachedIndex.clamp(0, chain.length - 1);
  final remaining = chain.length - 1 - reached;

  String name(int i) => chain[i].nameIn(language);

  // Arrived. There is nothing left to count and the ride is about to end.
  if (remaining <= 0) {
    // Carried past it. The same words as the screen and the voice.
    if (carriedTo != null) {
      return (
        title: 'You passed ${name(reached)}',
        text: 'Get off here, at ${carriedTo.nameIn(language)}',
      );
    }
    return (title: 'Travel Mode', text: 'At ${name(reached)}');
  }

  // AT a station names the platform the rider can see out of the window, which
  // is the one thing they can check the app against. Between stations there is
  // nothing to check, so it names what is coming instead.
  final next = name(reached + 1);
  final title = atStation
      ? 'At ${name(reached)}'
      : nextMinutes == null || held
      ? 'Next: $next'
      : 'Next: $next, in $nextMinutes min';

  // THE LAST LEG NAMES THE ARRIVAL RATHER THAN COUNTING IT: the rider on it
  // wants to know that the next doors that open are theirs.
  final end = name(chain.length - 1);
  final left = remaining == 1
      ? 'Your stop is next'
      : arrival != null && !held
      ? '$end in ${arrivalWords(arrival)}'
      : '$remaining stations to $end';
  final sentences = [
    if (held) 'Held up',
    left,
    if (remaining > 1 && changes.contains(chain[reached + 1].id))
      'Change at $next'
    else if (wakesAt != null && wakesAt > reached && wakesAt < chain.length)
      'Wakes you at ${name(wakesAt)}',
  ];
  return (
    title: title,
    text: sentences.length == 1 ? left : '${sentences.join('. ')}.',
  );
}

/// What the same notification says while the alarm rings. The station is the
/// one to get off at, which on a ride with a change is not the last one.
({String title, String text}) wakeNotification(
  List<Station> chain,
  String? stationId,
  AppLanguage language,
) {
  for (final station in chain) {
    if (station.id == stationId) {
      return (title: 'Wake up', text: '${station.nameIn(language)} is next');
    }
  }
  return (title: 'Wake up', text: 'Your stop is next');
}
