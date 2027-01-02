/// The speed a fix really carries, or -1 when it carries none.
///
/// ANDROID SAYS 0.0 FOR "I DO NOT KNOW". A position worked out from Wi-Fi or
/// phone masts has no speed, Android then answers `getSpeed()` with 0.0, and
/// the plugin passes that on without `hasSpeed()`. On 31 Dec 2026 a 3T rode
/// Ghansoli to Thane at up to 70 km/h with every fix reading 0.0, and the speed
/// screen could call that "Stopped". An iPhone on the same train sent -1.
///
/// The accuracy of the speed is what tells the two apart: it is zero or absent
/// on those positions, and above zero when satellites measured the speed. Read
/// off the 3T's own location records the same evening. A phone older than
/// Android 8 never gives it, so there a standing train reads as unknown.
///
/// FOR THE SPEED SCREEN ONLY. The wake alarm already skips a fix this slow, and
/// wind-down was tuned on rides whose fixes had these zeros in them.
double reportedSpeedMs({
  required double speed,
  required double? speedAccuracy,
  required bool isAndroid,
}) {
  final measured = !isAndroid || speed != 0 || (speedAccuracy ?? 0) > 0;
  return measured ? speed : -1;
}
