/// The app's type scale.
///
/// Set on 30 Dec 2026 with the redesign, for Hanken Grotesk at 1080x1920 on
/// the owner's 3T. Two weights only: w600 to read, w700 for what a thumb
/// presses. Few things speak loudly (a count, a station), the rest stays calm.
///
/// NOTHING THAT CARRIES A WORD GOES UNDER [small]. Riders in their fifties
/// read this in sunlight on a cheap phone.
abstract final class TypeScale {
  /// The remaining-station count, and a speed. The only numbers big enough to
  /// be read from a pocket at arm's length.
  static const hero = 80.0;

  /// The one station a screen is about: where the rider is, or their stop.
  static const station = 52.0;

  /// A setup page's or a warning's one sentence.
  static const display = 29.0;

  /// The one sentence a screen was opened to say.
  static const headline = 35.0;

  /// The destination at the end of a journey's line.
  static const destination = 27.0;

  /// A screen's own name, a section's name, a route in words.
  static const title = 22.0;

  /// A destination that starts a ride when pressed.
  static const row = 20.0;

  /// A station along a line.
  static const stop = 18.5;

  /// A button, and a row that takes a tap.
  static const button = 18.0;

  /// A sentence.
  static const body = 16.5;

  /// The quiet line above or beside something.
  static const label = 16.0;

  /// The second line under a row. The smallest text in the app.
  static const small = 15.0;
}
