import 'package:flutter/material.dart';

import '../theme/palette.dart';
import '../theme/type_scale.dart';
import 'rail_row.dart';

/// One place on a short line: its name, a few words about it, and its time.
/// For the screens that show two or three places and not a whole ride.
class RailStop extends StatelessWidget {
  const RailStop({
    super.key,
    required this.name,
    required this.color,
    this.aside,
    this.time,
    this.mark = RailMark.stop,
    this.above,
    this.below,
    this.dashed = false,
  });

  final String name;
  final Color color;

  /// "Your stop". Beside the name when it fits, under it when not.
  final String? aside;
  final String? time;
  final RailMark mark;
  final Color? above;
  final Color? below;

  /// The line is the way they did NOT go.
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scale = MediaQuery.textScalerOf(context);
    final quiet = mark == RailMark.stop;
    final size = mark == RailMark.end ? TypeScale.destination : TypeScale.stop;
    return RailRow(
      mark: mark,
      color: color,
      above: above,
      below: below,
      dashed: dashed,
      centreY: 10 + scale.scale(size) * 0.6,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Wrap(
                spacing: 9,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    name,
                    style: TextStyle(
                      fontSize: size,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: quiet ? palette.textSoft : palette.text,
                    ),
                  ),
                  if (aside case final aside?)
                    Text(
                      aside,
                      style: TextStyle(
                        fontSize: TypeScale.small,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: palette.textSoft,
                      ),
                    ),
                ],
              ),
            ),
            if (time case final time?) ...[
              const SizedBox(width: 10),
              Text(
                time,
                style: TextStyle(
                  fontSize: TypeScale.stop,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  color: quiet ? palette.textSoft : palette.text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
