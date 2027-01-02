import 'package:flutter/material.dart';

import '../services/arrival_estimate.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import 'app_icon.dart';
import 'pressable.dart';
import 'swap.dart';

/// How fast, and how far still: the two numbers of a navigation app, in one
/// bar that opens the rest.
class TripBar extends StatelessWidget {
  const TripBar({
    super.key,
    required this.kmh,
    required this.timing,
    required this.kmLeft,
    this.onTap,
    this.fastestKmh,
  });

  /// Null when the phone has no speed to give, which is NOT a standing train.
  final double? kmh;
  final RideTiming timing;

  /// Along the line to the rider's stop. Always known, so it stands in
  /// whenever a time would be a guess.
  final double kmLeft;

  /// Opens the map. Null on the map itself, where the end of the bar gives the
  /// fastest of this ride instead.
  final VoidCallback? onTap;
  final double? fastestKmh;

  static String kmWords(double km) => km < 1
      ? 'Under 1 km'
      : km < 9.95
      ? '${km.toStringAsFixed(1)} km'
      : '${km.round()} km';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final kmh = this.kmh;
    final stopped = kmh != null && kmh.round() == 0;
    final range = timing.arrival;
    final (String left, String leftUnder) = timing.held
        ? ('Held up', '${kmWords(kmLeft)} to go')
        : range != null
        ? ('${range.from} to ${range.to} min', 'to your stop')
        : (kmWords(kmLeft), 'to your stop');
    final speedWords = kmh == null
        ? 'Speed not known'
        : stopped
        ? 'Stopped'
        : '${kmh.round()} km/h';
    final bar = Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: EdgeInsets.fromLTRB(16, 8, onTap == null ? 12 : 8, 8),
      decoration: BoxDecoration(
        color: palette.well,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Swap(
              alignment: Alignment.centerLeft,
              child: kmh == null
                  ? const _Cell(
                      key: ValueKey('unknown'),
                      'Speed',
                      'Waiting',
                      quiet: true,
                    )
                  : _SpeedCell(key: const ValueKey('known'), kmh: kmh),
            ),
          ),
          Container(
            width: 1,
            height: 34,
            margin: const EdgeInsets.only(right: 16),
            color: palette.hairline,
          ),
          Expanded(
            flex: 6,
            child: Swap(
              rise: 0.18,
              alignment: Alignment.centerLeft,
              child: _Cell(
                // A distance counts down by itself, every few seconds near the
                // stop. Only a change of what is said is worth a fade.
                key: ValueKey(
                  timing.held
                      ? 'held'
                      : range == null
                      ? 'distance'
                      : left,
                ),
                left,
                leftUnder,
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (onTap != null)
            const _MapTile()
          else if (fastestKmh case final fastest?)
            _Cell('${fastest.round()}', 'fastest', atEnd: true),
        ],
      ),
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Semantics(
        button: onTap != null,
        label: onTap != null
            ? '$speedWords. $left $leftUnder. Open the map'
            : '$speedWords. $left $leftUnder.'
                  '${fastestKmh == null ? '' : ' Fastest ${fastestKmh!.round()}'}',
        excludeSemantics: true,
        onTap: onTap,
        child: onTap == null ? bar : Pressable(onTap: onTap!, child: bar),
      ),
    );
  }
}

/// Shaped as the other cyan buttons. A bare word at the end of the bar read as
/// one more number, or as a button that was not finished.
class _MapTile extends StatelessWidget {
  const _MapTile();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = palette.onTint(palette.action);
    return Container(
      constraints: const BoxConstraints(minWidth: 60, minHeight: 50),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: palette.tint(palette.action),
        // The bar's corner less the gap between the two.
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AppIcon(AppGlyph.map, color: ink, size: 20),
          const SizedBox(height: 1),
          Text(
            'Map',
            style: TextStyle(
              fontSize: TypeScale.small,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
        ],
      ),
    );
  }
}

/// The number runs through what lies between two readings, as a needle would,
/// instead of jumping from 64 to 72.
class _SpeedCell extends StatelessWidget {
  const _SpeedCell({super.key, required this.kmh});

  final double kmh;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: kmh),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 600),
    curve: Motion.easeOut,
    builder: (context, shown, _) =>
        // By the number on the screen, so that "43" is never "Stopped".
        _Cell('${shown.round()}', shown.round() == 0 ? 'Stopped' : 'km/h'),
  );
}

class _Cell extends StatelessWidget {
  const _Cell(
    this.value,
    this.under, {
    super.key,
    this.quiet = false,
    this.atEnd = false,
  });

  final String value;
  final String under;
  final bool quiet;

  /// Against the right edge of the bar.
  final bool atEnd;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget line(String text, TextStyle style) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: atEnd ? Alignment.centerRight : Alignment.centerLeft,
      child: Text(text, maxLines: 1, softWrap: false, style: style),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: atEnd
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        line(
          value,
          TextStyle(
            fontSize: 21,
            height: 1.2,
            fontWeight: FontWeight.w700,
            color: quiet ? palette.textSoft : palette.text,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        line(
          under,
          TextStyle(
            fontSize: TypeScale.small,
            height: 1.25,
            fontWeight: FontWeight.w600,
            color: palette.textSoft,
          ),
        ),
      ],
    );
  }
}
