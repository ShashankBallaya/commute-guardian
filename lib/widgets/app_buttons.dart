import 'package:flutter/material.dart';

import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import 'app_icon.dart';
import 'pressable.dart';
import 'swap.dart';

/// Every button in the app. One file, because three copies of a primary button
/// is how a colour rule quietly stops being true.
///
/// THE LOUDNESS RULE, agreed with the owner on 29 Dec 2026:
///
///   [ButtonTone.solid]  the one moment a screen exists for. "I'm awake",
///                       "Start the ride".
///   [ButtonTone.tint]   an ordinary step, in the pale app colour.
///   [ButtonTone.quiet]  a way out that is not the expected answer.
///   [ButtonTone.end]    crimson, and it ends a ride. Nothing else wears it.
///
/// THE COLOUR IS THE APP'S, never a line's (2 Jan 2027): cyan is what the rider
/// presses, and a line's colour only ever means that line.
///
/// TAP, NEVER A DRAG. A failed slide on a crowded train looks like one that
/// worked, and then a rider believes the alarm is armed when no ride is
/// running.
enum ButtonTone { solid, tint, quiet, end }

class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onTap,
    this.tone = ButtonTone.solid,
    this.height = 56,
    this.fontSize = TypeScale.button,
    this.icon,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onTap;
  final ButtonTone tone;

  /// A FLOOR, not a fixed height: a label that wraps at a raised text size
  /// makes the button taller instead of losing its second line.
  final double height;
  final double fontSize;

  /// After the words, for a button that takes the rider somewhere.
  final AppGlyph? icon;

  /// Dimmed and inert, never hidden. A control that appears out of nowhere
  /// reads as the app changing its mind.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final action = palette.action;
    final (fill, ink) = switch (tone) {
      ButtonTone.solid => (action, palette.onFill),
      ButtonTone.tint => (palette.tint(action), palette.onTint(action)),
      ButtonTone.quiet => (palette.quietFill, palette.text),
      ButtonTone.end => (Palette.crimson, Palette.onCrimson),
    };
    final words = Text(
      label,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: fontSize,
        height: 1.2,
        fontWeight: FontWeight.w700,
        color: enabled ? ink : palette.textFaint,
      ),
    );
    final body = Container(
      constraints: BoxConstraints(minHeight: height),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: enabled ? fill : palette.quietFill,
        borderRadius: BorderRadius.circular(16),
      ),
      child: icon == null
          ? words
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: words),
                const SizedBox(width: 10),
                AppIcon(icon!, size: 22, color: words.style!.color!),
              ],
            ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      child: enabled ? Pressable(onTap: onTap, child: body) : body,
    );
  }
}

/// A short action at the end of a row: Remove, Undo, Fix, Stop.
///
/// Drawn 44 tall inside a 48 target, so a row of them does not touch.
class SmallButton extends StatelessWidget {
  const SmallButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final action = palette.action;
    return Semantics(
      button: true,
      child: Pressable(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            decoration: BoxDecoration(
              color: palette.tint(action),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: TypeScale.label,
                  fontWeight: FontWeight.w700,
                  color: palette.onTint(action),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A sentence that takes a tap: "Not now", "I've fixed it, check again".
///
/// Quiet is a colour decision and never a licence to go under 48 dp.
class QuietAction extends StatelessWidget {
  const QuietAction({
    super.key,
    required this.label,
    required this.onTap,
    this.framed = false,
  });

  /// For one that DOES something, beside a plain way out like "Not now". Bare
  /// words there read as a note and not as a button.
  final bool framed;

  final String label;

  /// Null while the control is answering its last press. It then takes no press
  /// and gives no press feedback, because a scale on a control that will not
  /// act is a lie about what the press did.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final body = Container(
      constraints: const BoxConstraints(minHeight: 50),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: framed
          ? BoxDecoration(
              color: context.palette.quietFill,
              borderRadius: BorderRadius.circular(16),
            )
          : null,
      // Crossfades when the words change. A hard swap on a line of text reads
      // as a glitch, and here the words changing IS the answer.
      child: Swap(
        child: Text(
          label,
          key: ValueKey(label),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: TypeScale.body,
            fontWeight: FontWeight.w600,
            color: framed ? context.palette.text : context.palette.textSoft,
          ),
        ),
      ),
    );
    final onTap = this.onTap;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: onTap == null ? body : Pressable(onTap: onTap, child: body),
    );
  }
}

/// The way to a new ride, on Home and nowhere else: a pill with the app's
/// colour at its end. The one button in the app with its own shape, because it
/// is the path that always works when none of the rows above it is right.
class JourneyPill extends StatelessWidget {
  const JourneyPill({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      child: Pressable(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.fromLTRB(26, 7, 7, 7),
          decoration: BoxDecoration(
            color: palette.text,
            borderRadius: BorderRadius.circular(28),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: TypeScale.button,
                    fontWeight: FontWeight.w700,
                    color: palette.ground,
                  ),
                ),
              ),
              Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.action,
                  shape: BoxShape.circle,
                ),
                child: AppIcon(
                  AppGlyph.arrow,
                  size: 22,
                  weight: 2.2,
                  color: palette.onFill,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An icon that takes a tap, always 48 dp whatever the drawing's own size.
///
/// [label] is what a screen reader says. Not a Tooltip: that needs a hover or
/// a long press, and then draws a stock Material popup.
class IconAction extends StatelessWidget {
  const IconAction({
    super.key,
    required this.glyph,
    required this.label,
    required this.onTap,
  });

  final AppGlyph glyph;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: Pressable(
      onTap: onTap,
      child: SizedBox.square(
        dimension: 48,
        child: Center(
          child: AnimatedSwitcher(
            duration: Motion.swap,
            child: AppIcon(
              glyph,
              key: ValueKey(glyph),
              color: context.palette.textSoft,
            ),
          ),
        ),
      ),
    ),
  );
}
