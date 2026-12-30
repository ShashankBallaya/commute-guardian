import 'package:flutter/material.dart';

import '../theme/palette.dart';
import '../theme/type_scale.dart';
import 'app_icon.dart';
import 'pressable.dart';

/// The back arrow and title at the top of every pushed screen.
///
/// Five screens each drew their own, and they had drifted: arrows of two sizes,
/// targets of 40, 44 and 48 dp, two title weights, and three of them flashed
/// Material's ripple.
class ScreenHeader extends StatelessWidget {
  const ScreenHeader({
    super.key,
    required this.title,
    required this.backKey,
    required this.onBack,
  });

  final String title;
  final Key backKey;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Semantics(
          button: true,
          label: 'Back',
          child: Pressable(
            key: backKey,
            onTap: onBack,
            child: SizedBox(
              width: 48,
              height: 48,
              // Drawn at the LEFT of its target, so the arrow lines up with the
              // content below it while the thumb still gets the full 48.
              child: Align(
                alignment: Alignment.centerLeft,
                child: Transform.translate(
                  offset: const Offset(-8, 0),
                  child: AppIcon(
                    AppGlyph.back,
                    color: context.palette.textSoft,
                  ),
                ),
              ),
            ),
          ),
        ),
        // Expanded, so a raised font size shortens the title instead of
        // running it off the row.
        Expanded(
          // Beside the arrow rather than beside the arrow's 48 dp target.
          child: Transform.translate(
            offset: const Offset(-18, 0),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: TypeScale.title,
                fontWeight: FontWeight.w600,
                color: context.palette.text,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
