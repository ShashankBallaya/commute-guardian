import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/app_database.dart';
import '../state/journey_providers.dart';
import '../state/ride_providers.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/station_line.dart' show dayClockWords;
import '../widgets/route_glyph.dart';
import '../widgets/screen_header.dart';

/// Screen 7, History. Every ride this phone has recorded, newest first.
///
/// A RECORD, NOT A SHORTCUT. The rows carry no fill, because in this design
/// system a filled surface promises a tap, and nothing here takes one. That
/// was settled in the 28 Jul review by removing the fill rather than adding a
/// destination; "tap to ride it again" remains the obvious upgrade if history
/// ever needs to be somewhere riders go rather than somewhere they look.
///
/// The metadata is deliberately the honest set: how long, how many stations,
/// and WHETHER THE RIDE GOT THERE. That last one is the only field that says
/// whether the app did its job, which is why it survived the cut that dropped
/// the battery readings (those are a bench instrument, not a rider's record).
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rides = ref.watch(rideHistoryProvider);

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'History',
                backKey: const Key('history_back'),
                onBack: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: rides.when(
                  loading: () => const SizedBox.shrink(),
                  error: (_, _) => _Empty(
                    message: 'Your journeys could not be read just now.',
                  ),
                  data: (list) => list.isEmpty
                      ? const _Empty(
                          message:
                              'No journeys yet. Ride one and it will appear here.',
                        )
                      // A list starts at the top. The bottom-anchored rule is
                      // about where ACTIONS go, and there are none here.
                      : ListView.builder(
                          padding: const EdgeInsets.only(bottom: 24),
                          itemCount: list.length,
                          itemBuilder: (context, i) => _RideRow(ride: list[i]),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Text(
        message,
        style: TextStyle(
          fontSize: TypeScale.body,
          fontWeight: FontWeight.w600,
          color: context.palette.textSoft,
        ),
      ),
    );
  }
}

class _RideRow extends ConsumerWidget {
  const _RideRow({required this.ride});

  final JourneyRecord ride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final lines = ref.watch(
      rideLinesProvider((
        from: ride.originId,
        to: ride.destinationId,
        via: ride.viaLabel,
      )),
    );
    final small = TextStyle(
      fontSize: TypeScale.small,
      height: 1.25,
      fontWeight: FontWeight.w600,
      color: palette.textSoft,
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: ride.originName),
                      TextSpan(
                        text: ' → ',
                        style: TextStyle(color: palette.textFaint),
                      ),
                      TextSpan(text: ride.destinationName),
                    ],
                  ),
                  semanticsLabel:
                      '${ride.originName} to ${ride.destinationName}',
                  style: TextStyle(
                    fontSize: TypeScale.stop,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: palette.text,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // Right-aligned so a column of rides can be read down.
              Text(
                durationLabel(ride.startedAt, ride.endedAt),
                style: small.copyWith(fontSize: TypeScale.label),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(metaLine(context, ride), style: small),
          const SizedBox(height: 6),
          Row(
            children: [
              if (lines.isNotEmpty) ...[
                RouteGlyph(lines: [for (final id in lines) palette.line(id)]),
                const SizedBox(width: 10),
              ],
              // Only the EXCEPTION is brighter. A rider scanning for the ride
              // that went wrong should not have to read past the ones that
              // went right.
              Flexible(
                child: Text(
                  outcomeLabel(ride),
                  style: ride.reachedDestination
                      ? small
                      : small.copyWith(color: palette.text),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "4 min", or "1 h 12 min" once a ride runs past the hour, which the Kasara
/// and Karjat legs do comfortably.
///
/// Anything under a minute is NAMED rather than floored. `inMinutes` truncates,
/// so a bench run or a journey the rider cancels on the platform used to render
/// as "0 min", which reads on a real screen as a field that failed to load
/// rather than as a very short ride.
String durationLabel(DateTime startedAt, DateTime endedAt) {
  final minutes = endedAt.difference(startedAt).inMinutes;
  if (minutes == 0) return 'under a minute';
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '$hours h' : '$hours h $rest min';
}

/// "Thu 23 Jul • 14:55 • 2 stations • via Dadar". The outcome is NOT part of
/// this; it is rendered separately by [_RideRow] so it can carry its own
/// emphasis. See [outcomeLabel].
///
/// Bullet separators and no dashes, per the copy rule. The time is when the
/// ride ENDED, which is what the debug sheet has always shown and what the
/// approved frame's numbers were taken from.
String metaLine(BuildContext context, JourneyRecord ride) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final t = ride.endedAt;
  final day = days[t.weekday - 1];
  final stations = ride.stationCount == 1
      ? '1 station'
      : '${ride.stationCount} stations';
  // LAST, and only when there was a choice. A direct ride has no "which way"
  // to answer and rows written before schema 4 were never asked, so both say
  // nothing rather than saying "direct" at a rider who never picked.
  final via = ride.viaLabel;
  return [
    '$day ${t.day} ${months[t.month - 1]}',
    dayClockWords(context, t),
    stations,
    ?via,
  ].join(' • ');
}

/// Whether the ride got there. Kept as its own function because it is the only
/// field on this screen that judges the app rather than describing the ride.
String outcomeLabel(JourneyRecord ride) {
  final alarm = alarmWords(
    rung: ride.alarmsRung,
    answered: ride.alarmsAnswered,
    wokenAt: ride.wokenAtName,
  );
  return [
    ride.reachedDestination ? 'Reached' : 'Ended early',
    if (alarm != null) alarm[0].toLowerCase() + alarm.substring(1),
  ].join(' • ');
}

/// What the alarm did on a ride, or null when it never rang or nobody wrote it
/// down. An alarm nobody answered is said plainly: it is the one thing a rider,
/// or we, would want to know about.
String? alarmWords({int? rung, int? answered, String? wokenAt}) {
  if (rung == null || rung == 0) return null;
  if ((answered ?? 0) < rung) return 'Alarm not answered';
  return wokenAt == null ? 'Alarm answered' : 'Woken at $wokenAt';
}
