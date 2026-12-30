import '../models/app_settings.dart';
import '../models/station.dart';
import 'arrival_estimate.dart';

/// The second line of the ongoing Travel Mode notification, rebuilt every time
/// the ride's position changes.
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
  bool held = false,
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
    return (title: 'Travel Mode', text: 'At ${name(reached)}');
  }

  // THE LAST LEG NAMES THE ARRIVAL RATHER THAN COUNTING IT. "1 stops to go"
  // is the tell of a counter nobody read on a phone, and the rider on that leg
  // does not want a number anyway: they want to know the next doors that open
  // are theirs.
  final title = remaining == 1 ? 'Your stop is next' : '$remaining stops to go';

  // AT a station names the platform the rider can see out of the window, which
  // is the one thing they can check the app against. Between stations there is
  // nothing to check, so it names what is coming instead.
  final where = atStation
      ? 'At ${name(reached)}'
      : 'Next: ${name(reached + 1)}';
  // Short, because a lock screen cuts the end off: that it is standing is the
  // news, and the app has the rest.
  if (held) return (title: title, text: '$where. Held up');
  if (arrival == null) return (title: title, text: where);
  return (
    title: title,
    text: '$where. ${name(chain.length - 1)} in ${arrivalWords(arrival)}',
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
