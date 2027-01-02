import 'package:flutter/material.dart';

import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/rail_row.dart';
import '../widgets/rail_stop.dart';
import '../widgets/station_line.dart';
import 'travel_mode_screen.dart' show EndJourneyButton;

/// What the ride screen turns into when the train went the other way.
///
/// IT SAYS WHAT THE VOICE SAID, in the same words: a rider who heard half a
/// sentence over a crowd looks here for the rest of it.
///
/// "SEEM" IS LOAD BEARING. One station back along the line is strong evidence
/// and not proof, so the rider may overrule it, and nothing about the ride has
/// changed underneath: the alarm is still armed for their stop.
class WrongWayScreen extends StatelessWidget {
  const WrongWayScreen({
    super.key,
    required this.originName,
    required this.destinationName,
    required this.nearName,
    required this.onKeepGoing,
    required this.onEndJourney,
    this.lineId,
    this.startedAt,
    this.at,
    this.corner,
  });

  final String originName;
  final String destinationName;

  /// The station they were seen at, one stop the wrong way.
  final String nearName;
  final String? lineId;
  final DateTime? startedAt;

  /// When they were seen there.
  final DateTime? at;
  final Widget? corner;
  final VoidCallback onKeepGoing;
  final VoidCallback onEndJourney;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = palette.line(lineId);
    String? time(DateTime? at) => at == null ? null : clockWords(context, at);
    final soft = TextStyle(
      fontSize: TypeScale.stop,
      height: 1.35,
      fontWeight: FontWeight.w600,
      color: palette.textSoft,
    );
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$originName to $destinationName',
                          // The long names come again under it.
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: soft.copyWith(height: 1.2),
                        ),
                      ),
                      ?corner,
                    ],
                  ),
                  Expanded(
                    child: FillOrScroll(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 22),
                          Semantics(
                            header: true,
                            liveRegion: true,
                            child: Text.rich(
                              TextSpan(
                                text: 'You seem to be heading away from ',
                                children: [
                                  TextSpan(
                                    text: destinationName,
                                    style: TextStyle(color: color),
                                  ),
                                ],
                              ),
                              style: TextStyle(
                                fontSize: TypeScale.headline,
                                height: 1.12,
                                letterSpacing: -0.5,
                                fontWeight: FontWeight.w700,
                                color: palette.text,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'If this is the wrong train, get off at the next '
                            'station and cross to the other platform.',
                            style: soft,
                          ),
                          const SizedBox(height: 18),
                          RailStop(
                            name: 'You are here',
                            aside: 'near $nearName',
                            time: time(at),
                            mark: RailMark.now,
                            color: color,
                            below: color,
                          ),
                          RailStop(
                            name: originName,
                            aside: 'You started here',
                            time: time(startedAt),
                            color: color,
                            above: color,
                          ),
                          // Its own row: the line before it is solid, and this
                          // one is the way the train did not go.
                          RailRow(
                            below: palette.textFaint,
                            dashed: true,
                            child: const SizedBox(height: 22),
                          ),
                          RailStop(
                            name: destinationName,
                            aside: 'The other way',
                            mark: RailMark.end,
                            color: color,
                          ),
                          const Spacer(),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              'Travel Mode is still on.',
                              textAlign: TextAlign.center,
                              style: soft.copyWith(fontSize: TypeScale.label),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  AppButton(
                    key: const Key('wrong_way_keep_going'),
                    label: 'This is my train, keep going',
                    tone: ButtonTone.quiet,
                    onTap: onKeepGoing,
                  ),
                  const SizedBox(height: 10),
                  EndJourneyButton(onConfirmed: onEndJourney),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
