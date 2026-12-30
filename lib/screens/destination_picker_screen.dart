import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/station_repository.dart';
import '../models/line.dart';
import '../models/station.dart';
import '../state/journey_providers.dart';
import '../state/ride_providers.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/line_strip.dart';
import '../widgets/pressable.dart';
import '../widgets/screen_header.dart';

/// Screen 2, New journey. The DESTINATION picker, and only that.
///
/// Origin is never picked here: it is detected live from GPS, which is why
/// SavedRoute stores no origin. Approved 28 Jul 2026.
///
/// Two states, and the second one is the screen. The field autofocuses, so a
/// rider spends their time looking at results with the keyboard up, not at the
/// resting list.
///
///   RESTING, no query: recent destinations, then the stations on whichever
///   line the rider is standing on.
///   TYPING: matches only. "Recent" disappears the moment a query exists,
///   because only three or four rows fit above the keyboard and an eyebrow
///   saying "Recent" over rows that do not contain the query reads as a broken
///   filter.
///
/// Every row is a live trigger: a tap picks the destination and the caller
/// starts the ride. Nothing else tappable may live on a row, which is why the
/// save star was removed and why saving a route belongs at journey end.
class DestinationPickerScreen extends ConsumerStatefulWidget {
  const DestinationPickerScreen({super.key, required this.onPicked});

  final void Function(Station destination) onPicked;

  @override
  ConsumerState<DestinationPickerScreen> createState() =>
      _DestinationPickerScreenState();
}

class _DestinationPickerScreenState
    extends ConsumerState<DestinationPickerScreen> {
  /// Per-screen ephemeral state, deliberately not a provider: losing it costs
  /// the rider one keystroke.
  final TextEditingController _field = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(stationRepositoryProvider).valueOrNull;
    final searching = _query.trim().isNotEmpty;
    // The station the rider is standing at. It is in this list like any other
    // and it is the one row that cannot become a ride.
    final originId = ref.watch(journeyDraftProvider).originId;
    // The other end of the rider's own foot overbridge. Standing at Dadar
    // Central, "Dadar Western" is a walk across a bridge, not a train ride, and
    // JourneyPlanner refuses it outright. Offering it would be offering a ride
    // that cannot exist, on the one screen where every row starts a journey.
    final acrossBridgeId = _walkPartnerOf(repo, originId);

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                title: 'New journey',
                backKey: const Key('picker_back'),
                onBack: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(height: 6),
              _SearchField(
                controller: _field,
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 6),
              if (repo != null)
                Expanded(
                  child: searching
                      ? _Results(
                          repo: repo,
                          query: _query,
                          stations: _matches(repo),
                          originId: originId,
                          acrossBridgeId: acrossBridgeId,
                          onPicked: widget.onPicked,
                        )
                      : _Resting(
                          repo: repo,
                          originId: originId,
                          acrossBridgeId: acrossBridgeId,
                          onPicked: widget.onPicked,
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Station.matches is the one search rule: English, Hindi, Marathi and the
  /// railway code, case-insensitive SUBSTRING. Substring rather than prefix is
  /// deliberate and visible in results ("tha" finds Vithalwadi); fuzzy is not
  /// offered, so a typo finds nothing.
  ///
  /// Data order, not relevance-ranked. The approved mockup happens to show
  /// Kalyan above Kalwa, which would imply recency weighting; that is a real
  /// rule nobody has built, and ride history already knows the answer if it
  /// ever proves necessary.
  /// The station across the foot overbridge from [originId], read out of the
  /// bundled walk-interchange pairs rather than hardcoded here: the generator
  /// owns which stations are joined on foot, and today that is Dadar and
  /// Parel/Prabhadevi.
  static String? _walkPartnerOf(StationRepository? repo, String? originId) {
    if (repo == null || originId == null) return null;
    for (final pair in repo.walkInterchanges) {
      if (pair.length != 2) continue;
      if (pair[0] == originId) return pair[1];
      if (pair[1] == originId) return pair[0];
    }
    return null;
  }

  List<Station> _matches(StationRepository repo) {
    return [
      for (final station in repo.stationsById.values)
        if (station.matches(_query)) station,
    ];
  }
}

/// One line to write on, large, because it is the only question on the screen.
class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    const style = TextStyle(fontSize: 25, fontWeight: FontWeight.w600);
    final rule = UnderlineInputBorder(
      borderSide: BorderSide(color: palette.text, width: 1.5),
    );
    return TextField(
      key: const Key('destination_search'),
      controller: controller,
      onChanged: onChanged,
      autofocus: true,
      cursorColor: palette.text,
      style: style.copyWith(color: palette.text),
      decoration: InputDecoration(
        // The screen only ever sets the destination, so the hint says so.
        // "Search station" never told the rider which end.
        hintText: 'Where to?',
        hintStyle: style.copyWith(color: palette.textFaint),
        filled: false,
        border: rule,
        enabledBorder: rule,
        focusedBorder: rule,
        contentPadding: const EdgeInsets.only(top: 12, bottom: 9),
        isDense: true,
      ),
    );
  }
}

/// No query yet: what the rider is most likely to want, then where they are.
class _Resting extends ConsumerWidget {
  const _Resting({
    required this.repo,
    required this.originId,
    required this.acrossBridgeId,
    required this.onPicked,
  });

  final StationRepository repo;
  final String? originId;

  /// The far side of the rider's own foot overbridge, if they are standing at
  /// one. Shown, but never tappable.
  final String? acrossBridgeId;
  final void Function(Station) onPicked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recents =
        ref.watch(recentDestinationsProvider).valueOrNull ?? const [];
    final lines = _linesThrough(originId);

    return CustomScrollView(
      slivers: [
        if (recents.isNotEmpty) ...[
          _StationList(
            repo: repo,
            originId: originId,
            acrossBridgeId: acrossBridgeId,
            eyebrow: 'Recent',
            showLines: true,
            stations: [
              for (final ride in recents)
                if (repo.stationsById[ride.destinationId] != null)
                  repo.stationsById[ride.destinationId]!,
            ],
            onPicked: onPicked,
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
        // The rider's own line, because most destinations are on it.
        for (final entry in lines.entries) ...[
          _StationList(
            repo: repo,
            originId: originId,
            acrossBridgeId: acrossBridgeId,
            eyebrow: '${entry.key} line',
            stations: _alphabetical(entry.value),
            onPicked: onPicked,
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
        if (lines.isEmpty)
          _StationList(
            repo: repo,
            originId: originId,
            acrossBridgeId: acrossBridgeId,
            eyebrow: 'All stations',
            showLines: true,
            stations: _alphabetical(repo.stationsById.keys.toList()),
            onPicked: onPicked,
          ),
      ],
    );
  }

  /// The lines through [stationId], MERGED BY SPOKEN NAME.
  ///
  /// Kalyan sits on three Line records (the trunk, Kasara and Karjat) and all
  /// three are called "Central", so one card per record would render three
  /// identical "Central line" eyebrows over overlapping lists. Grouping by
  /// shortName is also what the rider means: at Kalyan, "Central line" is
  /// everywhere Central can take them.
  Map<String, List<String>> _linesThrough(String? stationId) {
    if (stationId == null) return const {};
    final byName = <String, List<String>>{};
    for (final line in repo.linesById.values) {
      if (!line.stationIds.contains(stationId)) continue;
      byName
          .putIfAbsent(line.shortName, () => <String>[])
          .addAll(line.stationIds);
    }
    return byName;
  }

  List<Station> _alphabetical(List<String> ids) {
    // Deduped: merged branches share their trunk stations.
    final stations = [
      for (final id in ids.toSet())
        if (repo.stationsById[id] != null) repo.stationsById[id]!,
    ];
    stations.sort((a, b) => a.name.compareTo(b.name));
    return stations;
  }
}

/// A query exists: matches, and nothing else.
class _Results extends StatelessWidget {
  const _Results({
    required this.repo,
    required this.query,
    required this.stations,
    required this.originId,
    required this.acrossBridgeId,
    required this.onPicked,
  });

  final StationRepository repo;
  final String query;
  final List<Station> stations;
  final String? originId;

  /// The far side of the rider's own foot overbridge, if they are standing at
  /// one. Shown, but never tappable.
  final String? acrossBridgeId;
  final void Function(Station) onPicked;

  @override
  Widget build(BuildContext context) {
    if (stations.isEmpty) {
      // Substring, not fuzzy, so a typo genuinely finds nothing. Say that
      // plainly rather than showing an empty card.
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Text(
          'No station by that name.',
          style: TextStyle(
            fontSize: TypeScale.body,
            color: context.palette.textSoft,
          ),
        ),
      );
    }
    return CustomScrollView(
      slivers: [
        _StationList(
          repo: repo,
          query: query,
          stations: stations,
          showLines: true,
          originId: originId,
          acrossBridgeId: acrossBridgeId,
          onPicked: onPicked,
        ),
      ],
    );
  }
}

class _StationList extends StatelessWidget {
  const _StationList({
    required this.repo,
    this.eyebrow,
    this.query = '',
    this.showLines = false,
    required this.stations,
    required this.originId,
    required this.acrossBridgeId,
    required this.onPicked,
  });

  final StationRepository repo;
  final String? eyebrow;
  final String query;

  /// Whether each row says which line it is on. Off under a line's own name,
  /// where every row would repeat the heading.
  final bool showLines;
  final List<Station> stations;
  final String? originId;

  /// The far side of the rider's own foot overbridge, if they are standing at
  /// one. Shown, but never tappable.
  final String? acrossBridgeId;
  final void Function(Station) onPicked;

  @override
  Widget build(BuildContext context) {
    final eyebrow = this.eyebrow;
    final lead = eyebrow == null ? 0 : 1;
    // A SLIVER, so only the rows on screen are built. With no origin this holds
    // every station in the network, and all of them were once laid out in the
    // same frame as the page push and the keyboard.
    return SliverList.builder(
      itemCount: stations.length + lead,
      itemBuilder: (context, index) {
        if (index < lead) {
          return Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 8),
            child: Text(
              eyebrow!,
              style: TextStyle(
                fontSize: TypeScale.label,
                fontWeight: FontWeight.w600,
                color: context.palette.textSoft,
              ),
            ),
          );
        }
        final station = stations[index - lead];
        return _StationRow(
          station: station,
          query: query,
          lines: showLines
              ? [
                  for (final id in LineWindow.linesThrough(repo, station.id))
                    repo.linesById[id]!,
                ]
              : const [],
          isOrigin: station.id == originId,
          isAcrossBridge:
              acrossBridgeId != null && station.id == acrossBridgeId,
          // No rule over the very first row: the search line is right there.
          ruled: index > 0,
          onPicked: onPicked,
        );
      },
    );
  }
}

/// The whole row is the trigger and there is nothing else on it.
///
/// EXCEPT THE ROW THE RIDER IS STANDING ON. A ride to where you already are is
/// refused by JourneyPlanner, so tapping it did nothing at all, on a screen
/// where every other row starts a journey. The row says why instead, in the
/// slot the code would have used, and takes no press. Answering before the tap
/// beats explaining after it.
class _StationRow extends StatelessWidget {
  const _StationRow({
    required this.station,
    required this.query,
    required this.lines,
    required this.isOrigin,
    required this.isAcrossBridge,
    required this.ruled,
    required this.onPicked,
  });

  final Station station;
  final String query;
  final List<Line> lines;
  final bool isOrigin;

  /// The rider is at the other end of this station's foot overbridge. Same
  /// treatment as [isOrigin] and for the same reason: there is no ride here.
  final bool isAcrossBridge;
  final bool ruled;
  final void Function(Station) onPicked;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final note = isOrigin
        ? "You're here"
        : isAcrossBridge
        ? 'Across the bridge'
        : null;
    final row = Container(
      constraints: BoxConstraints(minHeight: lines.isEmpty ? 54 : 64),
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: ruled
          ? BoxDecoration(
              border: Border(top: BorderSide(color: palette.hairline)),
            )
          : null,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                _name(palette, dim: note != null),
                if (lines.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  _LinesLabel(lines: lines),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          // The code is on the platform boards, and it is what separates
          // Dadar (DDR) from Dadar Western.
          Text(
            note ?? station.code,
            style: TextStyle(
              fontSize: TypeScale.small,
              fontWeight: FontWeight.w600,
              color: palette.textSoft,
            ),
          ),
        ],
      ),
    );
    final key = Key('station_row_${station.id}');
    // Dimmed rather than hidden: a list of the rider's own line without their
    // own station reads as missing data.
    if (note != null) return KeyedSubtree(key: key, child: row);
    return Semantics(
      button: true,
      child: PressableRow(key: key, onTap: () => onPicked(station), child: row),
    );
  }

  /// The letters the rider typed are the bright ones, so a match in the middle
  /// of a name ("tha" in Vithalwadi) does not look like a mistake.
  Widget _name(Palette palette, {required bool dim}) {
    final name = station.name;
    final typed = query.trim();
    final at = typed.isEmpty
        ? -1
        : name.toLowerCase().indexOf(typed.toLowerCase());
    final style = TextStyle(
      fontSize: TypeScale.stop,
      height: 1.2,
      fontWeight: FontWeight.w600,
      color: dim || at >= 0 ? palette.textSoft : palette.text,
    );
    if (at < 0) return Text(name, style: style);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: name.substring(0, at)),
          TextSpan(
            text: name.substring(at, at + typed.length),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: dim ? null : palette.text,
            ),
          ),
          TextSpan(text: name.substring(at + typed.length)),
        ],
      ),
      style: style,
    );
  }
}

/// Which line or lines a station is on, as a bit of each line and its name.
class _LinesLabel extends StatelessWidget {
  const _LinesLabel({required this.lines});

  final List<Line> lines;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final names = {for (final line in lines) line.shortName};
    final colors = {for (final line in lines) palette.line(line.id)};
    return Row(
      children: [
        for (final color in colors)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: CustomPaint(
              size: const Size(22, 12),
              painter: _StopPainter(color, palette.ground),
            ),
          ),
        Expanded(
          child: Text(
            names.length == 1 ? '${names.single} line' : names.join(', '),
            style: TextStyle(
              fontSize: TypeScale.small,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: palette.textSoft,
            ),
          ),
        ),
      ],
    );
  }
}

class _StopPainter extends CustomPainter {
  const _StopPainter(this.color, this.ground);

  final Color color;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    canvas
      ..drawLine(
        Offset(0, centre.dy),
        Offset(size.width, centre.dy),
        Paint()
          ..color = color
          ..strokeWidth = 4,
      )
      ..drawCircle(centre, 4, Paint()..color = ground)
      ..drawCircle(
        centre,
        4,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
  }

  @override
  bool shouldRepaint(_StopPainter old) =>
      old.color != color || old.ground != ground;
}
