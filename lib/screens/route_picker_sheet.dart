import 'package:flutter/material.dart';

import '../models/line.dart';
import '../models/route_option.dart';
import '../services/route_legs.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_icon.dart';
import '../widgets/pressable.dart';

/// C7c. The rider chooses her corridor, in the one place she cannot miss it.
///
/// ADR 0004, reported by a tester standing in Ghansoli: "I can go to CST
/// through Vashi and through Thane. My choice kaha se jau." The planner used to
/// answer with one route and never say that another existed, which is a
/// correctness bug with a safety hole under it. `WakeEscalation` walks the
/// interchanges the PLAN requires; a rider on another corridor never reaches
/// the one it is waiting at, the cursor never advances, and there is no alarm
/// at her stop at all.
///
/// A STEP, NOT A ROW IN THE COMMIT WINDOW, and that is the owner's call taken
/// against the ADR's own words ("default, do not block"). The ADR's argument
/// was that the 3 second commit window already catches a mis-tap, and three
/// seconds is not long enough to read two route cards, so the window was being
/// credited with a choice it never really offered. This appears before the
/// window, only when there is more than one way, and the window then runs
/// afterwards untouched.
///
/// IT BLOCKS, AND IT CANNOT TRAP. Every dismissal is a decision, not a dead
/// end: the scrim, the drag and the system back all mean "the one you had
/// already", which is the route a rider who never looks gets today. That is the
/// half of "do not block" worth keeping. A sheet that a pocketed phone could
/// leave sitting there, with no ride running and nothing said, would be a worse
/// failure than the one this fixes.
///
/// WHY A SHEET RATHER THAN A SCREEN. The journey she is starting stays on
/// screen behind it. A pushed screen would replace "Dadar to CSMT" with a list
/// of routes and make her hold the destination in her head while she reads
/// them.
Future<List<String>?> showRoutePicker({
  required BuildContext context,
  required String destinationName,
  required List<RouteOption> options,
  required List<String>? chosenChainIds,
  Map<String, Line> linesById = const {},
}) {
  return showModalBottomSheet<List<String>>(
    context: context,
    backgroundColor: context.palette.sheet,
    barrierColor: context.palette.ground.withValues(alpha: 0.72),
    // The list is short by construction, and the number is MEASURED rather
    // than capped: over 809 sampled pairs the worst on the whole network is
    // four (see `routeOptionsProvider`). ADR 0004's cap of six is unreachable
    // and deliberately not implemented. A long interchange chain at x1.3 text
    // is not short, so this scrolls rather than overflows.
    isScrollControlled: true,
    showDragHandle: false,
    // An edge as well as a fill: against the dimmed screen behind it the fill
    // alone separates by only a few points of light.
    shape: RoundedRectangleBorder(
      side: BorderSide(color: context.palette.hairline),
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (context) => RoutePickerSheet(
      destinationName: destinationName,
      options: options,
      chosenChainIds: chosenChainIds,
      linesById: linesById,
    ),
  );
}

/// The sheet's body, separated from [showRoutePicker] so a widget test can
/// pump it without a route stack.
class RoutePickerSheet extends StatelessWidget {
  const RoutePickerSheet({
    super.key,
    required this.destinationName,
    required this.options,
    required this.chosenChainIds,
    this.linesById = const {},
  });

  final String destinationName;
  final List<RouteOption> options;

  /// What she is riding right now, so the sheet can say which one that is. Null
  /// on the ordinary journey, where the first option is the default.
  final List<String>? chosenChainIds;

  /// The network's lines, so each route can be drawn in their colours. Without
  /// them the rows say everything in words.
  final Map<String, Line> linesById;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final current = chosenChainIds;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        // Never taller than most of the screen, so the ride she is starting is
        // still visible above it. That is the whole reason this is a sheet.
        constraints: BoxConstraints(maxHeight: media.size.height * 0.78),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Grabber(),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Which way to $destinationName?',
                    style: TextStyle(
                      fontSize: TypeScale.title,
                      fontWeight: FontWeight.w600,
                      color: context.palette.text,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    // NAMES THE CONSEQUENCE, because it is the reason the
                    // question is worth asking at all. She is not picking a
                    // preference, she is telling the app which stations to
                    // wake her at.
                    'We wake you at the changes on the route you pick.',
                    style: TextStyle(
                      fontSize: TypeScale.label,
                      height: 1.28,
                      fontWeight: FontWeight.w600,
                      color: context.palette.textSoft,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final option = options[index];
                  return _RouteRow(
                    linesById: linesById,
                    option: option,
                    // The first is what the planner would have given her
                    // silently, and it stays first: offering a choice must not
                    // move what a rider who never looks already gets.
                    isDefault: index == 0,
                    isCurrent: current != null && option.isChain(current),
                    onTap: () => Navigator.of(context).pop(option.chainIds),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The bar that says this sheet can be pulled down.
///
/// Material's own `showDragHandle` is off because it takes its colour from the
/// theme's colour scheme rather than from [Palette].
class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 36,
        height: 4,
        margin: const EdgeInsets.only(top: 12, bottom: 10),
        decoration: BoxDecoration(
          color: context.palette.textFaint,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// One way to make the journey. The whole row is the choice.
class _RouteRow extends StatelessWidget {
  const _RouteRow({
    required this.option,
    required this.linesById,
    required this.isDefault,
    required this.isCurrent,
    required this.onTap,
  });

  final RouteOption option;
  final Map<String, Line> linesById;
  final bool isDefault;
  final bool isCurrent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final marker = isCurrent
        ? 'Riding this'
        : isDefault
        ? 'Usual'
        : null;
    final legs = linesById.isEmpty
        ? const <RouteLeg>[]
        : journeyLegs(option.journey, linesById);
    return Semantics(
      button: true,
      child: Pressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(0, 14, 0, 16),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: palette.hairline)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Text(
                      option.viaLabel ?? 'Direct, no change',
                      style: TextStyle(
                        fontSize: TypeScale.row,
                        fontWeight: FontWeight.w600,
                        color: palette.text,
                      ),
                    ),
                  ),
                  if (marker != null) ...[
                    const SizedBox(width: 10),
                    Text(
                      marker,
                      style: TextStyle(
                        fontSize: TypeScale.small,
                        fontWeight: FontWeight.w600,
                        color: palette.textSoft,
                      ),
                    ),
                  ],
                  // As on every other row that opens something.
                  const SizedBox(width: 8),
                  Transform.translate(
                    offset: const Offset(4, 4),
                    child: AppIcon(
                      AppGlyph.forward,
                      size: 20,
                      color: palette.textSoft,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                option.factsLine,
                style: TextStyle(
                  fontSize: TypeScale.label,
                  fontWeight: FontWeight.w600,
                  color: palette.textSoft,
                ),
              ),
              if (legs.isNotEmpty) ...[
                const SizedBox(height: 12),
                _LegStrip(
                  legs: legs,
                  linesById: linesById,
                  direct: option.changes == 0,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The route as its lines, one after another, with a ring where the rider
/// changes. Each stretch is the same length: the stop count is in words above,
/// and a two-stop leg drawn to scale would have no room for its name.
class _LegStrip extends StatelessWidget {
  const _LegStrip({
    required this.legs,
    required this.linesById,
    required this.direct,
  });

  final bool direct;

  final List<RouteLeg> legs;
  final Map<String, Line> linesById;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // A direct ride can still run over two of our records (Kasara trains start
    // on the trunk). Nobody changes, so it is one line.
    final shown = direct ? [legs.first] : legs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 18,
          child: CustomPaint(
            painter: _LegPainter([
              for (final leg in shown) palette.line(leg.lineId),
            ], palette),
          ),
        ),
        const SizedBox(height: 5),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final leg in shown)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    shown.length > 2
                        ? linesById[leg.lineId]!.shortName
                        : '${linesById[leg.lineId]!.shortName} line',
                    style: TextStyle(
                      fontSize: TypeScale.small,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: palette.textSoft,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _LegPainter extends CustomPainter {
  const _LegPainter(this.colors, this.palette);

  final List<Color> colors;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final step = size.width / colors.length;
    double at(int i) => i == 0
        ? 6
        : i == colors.length
        ? size.width - 8
        : step * i + 4;
    for (var i = 0; i < colors.length; i++) {
      canvas.drawLine(
        Offset(at(i), y),
        Offset(at(i + 1), y),
        Paint()
          ..color = colors[i]
          ..strokeWidth = 4,
      );
    }
    void ring(double x, Color color, double r, double w) => canvas
      ..drawCircle(Offset(x, y), r, Paint()..color = palette.sheet)
      ..drawCircle(
        Offset(x, y),
        r,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = w,
      );
    canvas.drawCircle(Offset(at(0), y), 5.5, Paint()..color = colors.first);
    for (var i = 1; i < colors.length; i++) {
      ring(at(i), palette.text, 5, 2.5);
    }
    ring(at(colors.length), colors.last, 6, 3);
  }

  @override
  bool shouldRepaint(_LegPainter old) =>
      old.palette != palette ||
      old.colors.length != colors.length ||
      [
        for (var i = 0; i < colors.length; i++) old.colors[i] != colors[i],
      ].contains(true);
}
