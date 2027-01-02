import 'package:flutter/material.dart';

/// Every colour the app draws with, in its dark and its light version.
///
/// REPLACED THE NAVY AND GLASS SYSTEM ON 30 DEC 2026, after the owner approved
/// the full redesign in sketches. Three rules came across unchanged and are
/// still not up for debate:
///
///   1. CRIMSON MEANS END A RIDE and nothing else may use it.
///   2. There is no status red. "Unavailable" is inactive, not an error.
///   3. Ink is never pure black or pure white, so nothing glares.
///
/// Two rules are new. Colour now says WHICH LINE, so every accent on a ride
/// comes from [line] and never from a fixed green. And there is no cream or
/// beige anywhere: the neutrals are cool on purpose.
///
/// AN EXTENSION ON THE THEME, not a class of constants, because the rider can
/// switch between dark and light on the screen in front of them. Read it with
/// `context.palette`, which also rebuilds the widget when the switch is
/// flipped.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.brightness,
    required this.ground,
    required this.well,
    required this.sheet,
    required this.text,
    required this.textSoft,
    required this.textFaint,
    required this.hairline,
    required this.quietFill,
    required this.central,
    required this.western,
    required this.harbour,
    required this.transHarbour,
    required this.crimsonSoft,
    required this.onCrimsonSoft,
  });

  final Brightness brightness;

  /// The scaffold ground.
  final Color ground;

  /// A recess in [ground]: a switched-off switch, a segmented control's track.
  final Color well;

  /// A surface that floats over other content and so must be opaque.
  final Color sheet;

  /// Anything the rider acts on or must read.
  final Color text;

  /// Supporting words. 12:1 on the dark ground and 8:1 on the light one, far
  /// over the 4.5 floor, because this app is read in sunlight.
  final Color textSoft;

  /// Marks that carry no words of their own, such as the arrow between two
  /// stations. Never a sentence.
  final Color textFaint;

  /// The one-pixel rule between rows.
  final Color hairline;

  /// The fill of an ordinary button that belongs to no line.
  final Color quietFill;

  /// The app's own colour: buttons, switches, and anything of no line.
  Color get action =>
      isDark ? const Color(0xFF45D0F5) : const Color(0xFF006A8A);

  final Color central;
  final Color western;
  final Color harbour;
  final Color transHarbour;

  /// End journey at rest: a pale red that FILLS with [crimson] while held.
  final Color crimsonSoft;
  final Color onCrimsonSoft;

  /// CRIMSON MEANS END A RIDE. Nothing else may use it.
  ///
  /// The same in both versions, so the one dangerous colour never changes.
  static const crimson = Color(0xFF7A1B2A);
  static const onCrimson = Color(0xFFFFFFFF);

  static const dark = Palette(
    brightness: Brightness.dark,
    ground: Color(0xFF0B0D10),
    well: Color(0xFF1B1D21),
    sheet: Color(0xFF16181C),
    text: Color(0xFFF4F7FA),
    textSoft: Color(0xFFC5CCD5),
    textFaint: Color(0xFF87909B),
    hairline: Color(0xFF2A3038),
    quietFill: Color(0xFF24272C),
    central: Color(0xFFFF9A3D),
    western: Color(0xFF74B4F7),
    harbour: Color(0xFF63CC8E),
    transHarbour: Color(0xFFB79BF7),
    crimsonSoft: Color(0xFF32161C),
    onCrimsonSoft: Color(0xFFF4C3C9),
  );

  static const light = Palette(
    brightness: Brightness.light,
    ground: Color(0xFFF8F9FA),
    well: Color(0xFFE4E6E9),
    sheet: Color(0xFFFFFFFF),
    text: Color(0xFF12151A),
    textSoft: Color(0xFF454B54),
    textFaint: Color(0xFF6B717A),
    hairline: Color(0xFFD5D8DC),
    quietFill: Color(0xFFE4E6E9),
    central: Color(0xFFB34F0C),
    western: Color(0xFF1D62A8),
    harbour: Color(0xFF2B7A4B),
    transHarbour: Color(0xFF6D4BA8),
    crimsonSoft: Color(0xFFF3DFE2),
    onCrimsonSoft: Color(0xFF7A1B2A),
  );

  bool get isDark => brightness == Brightness.dark;

  /// The colour of a line, from its id in `mumbai_suburban.json`.
  ///
  /// The Uran trains are part of the Harbour line. The two Diva shuttles have
  /// no colour of their own on any Mumbai map and are run by Central. Null, and
  /// any id a future station file adds, falls back to Central, which is where
  /// the app launches.
  Color line(String? lineId) {
    final id = lineId ?? '';
    if (id.startsWith('western')) return western;
    if (id.startsWith('trans_harbour')) return transHarbour;
    if (id.startsWith('harbour') || id.startsWith('uran')) return harbour;
    return central;
  }

  /// Ink on a solid fill of a line colour or of [text].
  Color get onFill => isDark ? ground : const Color(0xFFFFFFFF);

  /// The part of a line the rider has not travelled yet.
  Color ahead(Color line) =>
      Color.alphaBlend(line.withValues(alpha: isDark ? 0.55 : 0.8), ground);

  /// The pale fill of an ordinary button in a line's colour.
  Color tint(Color line) {
    if (!isDark && line == central) return const Color(0xFFFFE0C4);
    return Color.alphaBlend(
      line.withValues(alpha: isDark ? 0.2 : 0.14),
      ground,
    );
  }

  /// Ink on [tint]. Darker than the line itself in light mode, where the line
  /// colour on its own pale tint would fall under the reading floor.
  Color onTint(Color line) =>
      isDark ? line : Color.lerp(line, const Color(0xFF000000), 0.18)!;

  /// Water and the other tracks on the map: there to place the ride by, and
  /// never louder than it.
  Color get mapWater =>
      isDark ? const Color(0xFF182B3A) : const Color(0xFFD3E4F0);
  Color get mapRail =>
      isDark ? const Color(0xFF2F343B) : const Color(0xFFCDD1D7);

  /// A raised panel. Only the debug screen still draws boxes.
  BoxDecoration card({double radius = 20}) => BoxDecoration(
    color: sheet,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: hairline),
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(covariant Palette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return Palette(
      brightness: t < 0.5 ? brightness : other.brightness,
      ground: mix(ground, other.ground),
      well: mix(well, other.well),
      sheet: mix(sheet, other.sheet),
      text: mix(text, other.text),
      textSoft: mix(textSoft, other.textSoft),
      textFaint: mix(textFaint, other.textFaint),
      hairline: mix(hairline, other.hairline),
      quietFill: mix(quietFill, other.quietFill),
      central: mix(central, other.central),
      western: mix(western, other.western),
      harbour: mix(harbour, other.harbour),
      transHarbour: mix(transHarbour, other.transHarbour),
      crimsonSoft: mix(crimsonSoft, other.crimsonSoft),
      onCrimsonSoft: mix(onCrimsonSoft, other.onCrimsonSoft),
    );
  }
}

extension PaletteOf on BuildContext {
  /// The colours of the version the rider has chosen.
  ///
  /// Falls back to dark rather than throwing, so a screen pumped on its own in
  /// a test, or drawn before the theme exists, still draws.
  Palette get palette => Theme.of(this).extension<Palette>() ?? Palette.dark;
}
