import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'motion.dart';
import 'palette.dart';

/// The bundled typeface. In the app rather than fetched, so the first frame on
/// a phone with no signal already wears it.
///
/// HINDI AND MARATHI ARE NOT IN IT, by the owner's choice (30 Dec 2026): they
/// draw in the phone's own Devanagari font, which on Android is Noto. Nothing
/// has to be named here for that, Flutter falls through to it by itself.
const appFontFamily = 'Hanken Grotesk';

/// The app's theme, in its dark or its light version.
///
/// A function rather than part of the app widget, so a test can mount a single
/// screen wearing the real theme instead of booting the whole app to get it.
ThemeData commuteGuardianTheme([Palette palette = Palette.dark]) {
  final base = ThemeData(
    brightness: palette.brightness,
    useMaterial3: true,
    fontFamily: appFontFamily,
  );
  return base.copyWith(
    extensions: [palette],
    scaffoldBackgroundColor: palette.ground,
    // Android only. iOS keeps the Cupertino slide, whose edge swipe IS the
    // back button on a phone that has none.
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: const QuickPageTransitionsBuilder(),
      },
    ),
    colorScheme: base.colorScheme.copyWith(
      surface: palette.ground,
      primary: palette.text,
      onSurface: palette.text,
    ),
    // One weight for reading and one for acting. At w400 this face goes thin
    // on a dark ground in daylight, so w600 is the floor everywhere.
    textTheme: base.textTheme
        .apply(bodyColor: palette.text, displayColor: palette.text)
        .copyWith(
          bodyMedium: base.textTheme.bodyMedium!.copyWith(
            color: palette.text,
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
          ),
        ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.well,
      labelStyle: TextStyle(color: palette.textSoft),
      hintStyle: TextStyle(color: palette.textFaint),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: palette.sheet,
      contentTextStyle: TextStyle(
        fontFamily: appFontFamily,
        fontWeight: FontWeight.w600,
        color: palette.text,
      ),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
}

/// The clock, the battery and the gesture bar, readable on [palette]'s ground.
///
/// Drawn from the app's own version and never from the phone's: the phone's
/// mode once put dark icons on a near-black ground (12 Aug 2026).
SystemUiOverlayStyle systemBarsFor(Palette palette) {
  final icons = palette.isDark ? Brightness.light : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: const Color(0x00000000),
    statusBarIconBrightness: icons,
    // iOS reads this one, and it names the BAR's brightness, not the icons'.
    statusBarBrightness: palette.brightness,
    systemNavigationBarColor: palette.ground,
    systemNavigationBarIconBrightness: icons,
  );
}
