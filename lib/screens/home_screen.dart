import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/app_database.dart';
import '../services/commit_announcer.dart';
import '../services/journey_suggestion.dart';
import '../state/journey_providers.dart';
import '../state/readiness_providers.dart';
import '../state/ride_providers.dart';
import '../theme/palette.dart';
import '../theme/type_scale.dart';
import '../widgets/app_buttons.dart';
import '../widgets/app_icon.dart';
import '../widgets/enter_once.dart';
import '../widgets/clear_of_clock.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/light_switch.dart';
import '../widgets/line_strip.dart';
import '../widgets/pressable.dart';
import '../widgets/route_glyph.dart';

/// Screen 1, Home. The screen a rider opens, and on a good day the only one
/// they touch: tap a destination, the ride starts.
///
/// STATES, keyed to journeys COMPLETED and never to routes saved, because a
/// rider who never saves anything would otherwise sit on an empty screen
/// forever:
///
///   1. FIRST RUN, no journey has ever completed. One promise, one button.
///   2. JOURNEYS BUT NOTHING SAVED. Recent destinations fill the rows, so a
///      rider who never saves keeps the two-tap start.
///   3. SAVED ROUTES EXIST. They lead, and recents fill what is left. Three
///      rows in all, because a fourth is out of the thumb's reach.
///
/// THE LINE AT THE TOP, THE ACTIONS AT THE BOTTOM. The rider's own line runs
/// down from the top of the phone with them on it, then turns off the edge.
/// Everything a thumb presses is under it.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({
    super.key,
    required this.onStartTo,
    required this.onNew,
    this.onResumeRide,
    this.onDeclineRide,
    this.onPhoneSteps,
    this.onHistory,
    this.onSettings,
    this.announcer,
  });

  /// Start a ride to this destination. Origin is never picked here: it is
  /// detected live from GPS, which is why SavedRoute does not store one.
  final void Function(String destinationStationId) onStartTo;

  /// Open the destination picker (Screen 2).
  final VoidCallback onNew;

  /// Pick a ride the OS killed back up, or null where there is nothing behind
  /// it (this screen pumped on its own in a test).
  ///
  /// A CALLBACK RATHER THAN A PROVIDER CALL, like every other action here:
  /// Screen 1 knows nothing about the service isolate, and resuming needs the
  /// orchestration that owns navigation. Declining does NOT need one, so it is
  /// not here: the notifier answers that by itself.
  final VoidCallback? onResumeRide;

  /// The rider declining that offer.
  ///
  /// HANDED UP SINCE 18 AUG 2026, and it used to be answered here. Declining
  /// stopped being something a screen can finish the moment it had to write a
  /// history row: the row is replanned from the store and written through the
  /// database, which is orchestration's work and not Screen 1's. Null keeps the
  /// old behaviour, forgetting the ride and nothing else, so this screen can
  /// still be pumped on its own without a database behind it.
  final VoidCallback? onDeclineRide;

  /// The steps for a phone brand that stops apps in the background. Offered
  /// beside a ride that was stopped, which is when a rider will do them.
  final VoidCallback? onPhoneSteps;

  /// Screen 7 and Screen 6, from the header row.
  ///
  /// Both nullable so this screen can still be pumped on its own in a test
  /// without inventing two destinations for it to navigate to.
  final VoidCallback? onHistory;
  final VoidCallback? onSettings;

  /// The engine the COMMIT WINDOW will speak through, handed here only so this
  /// screen can warm it. Injected so a test can count warm-ups without a TTS
  /// engine, and null in production, where this screen builds its own.
  ///
  /// SCREEN 1 DOES NOT SPEAK, AND MUST NOT START. This is the one thing it
  /// does with a voice: load it, silently, and hand nothing on. The window
  /// builds its own announcer as it always has; what it inherits is a warm
  /// engine, not an object.
  final CommitAnnouncer? announcer;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(_locateOnce());
    // AFTER THE FIX, NOT BEFORE IT. Both are fire-and-forget, but the fix is
    // what the rider is actually waiting on: it fills the origin the window
    // will speak, and a warm-up that delayed it would trade a real wait for a
    // theoretical one.
    unawaited(_warmVoiceOnce());
  }

  /// Loads the commit window's TTS engine while the rider is still reading.
  ///
  /// THE FREE TIME IS HERE AND NOWHERE ELSE. The window cannot warm its own
  /// engine: it speaks in the same instant it appears, and a clear preflight
  /// report takes a recents tap into it straight from `initState`. So on
  /// 9 Sep 2026 the first ride of every launch paid a 500 to 900 ms cold start
  /// (16 Aug bench) that no later ride paid, and on the 3T that was enough for
  /// the Sarvam welcome to speak over a commit line still in progress. The
  /// second tap sounded perfect because the engine was warm. This makes the
  /// first tap the second one.
  ///
  /// NOT DURING A RIDE. A rider back on Screen 1 mid-journey has the SERVICE
  /// engine announcing stations, and two engines live at once is the exact
  /// shape that wedged the iPhone announcer on 21 Aug 2026. A warm-up is
  /// silent, not absent: it still touches the audio path. There is also
  /// nothing to warm for, since a running ride never opens a commit window.
  Future<void> _warmVoiceOnce() async {
    if (ref.read(isRideRunningProvider)) return;
    await (widget.announcer ?? CommitAnnouncer()).warmUp();
  }

  /// Asks where the rider is, once, on arrival.
  ///
  /// Only when nobody has answered yet: another screen may already have a fix
  /// (today the debug screen does), and re-acquiring would throw away a good
  /// answer to ask the same question. The chip's tap is the retry.
  Future<void> _locateOnce() async {
    if (ref.read(nearestStationProvider).state != GpsState.locating) return;
    try {
      await ref.read(stationRepositoryProvider.future);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    await ref.read(nearestStationProvider.notifier).locate();
  }

  /// The station's name, or its id if the repository is not loaded yet.
  ///
  /// The id is a poor label and it is still better than an empty one: this
  /// card names the stop a sleeping rider is heading for, so it may degrade
  /// but it may never go blank.
  String _stationName(String stationId) {
    final repo = ref.read(stationRepositoryProvider).valueOrNull;
    return repo?.stationsById[stationId]?.name ?? stationId;
  }

  @override
  Widget build(BuildContext context) {
    final nearest = ref.watch(nearestStationProvider);
    final destinations = ref.watch(recentDestinationsProvider);
    // valueOrNull, not when(), for all of these: each is an ADDITION to this
    // screen, so a query that will not answer costs the rider that addition
    // and never the screen.
    final saved = ref.watch(savedRoutesProvider).valueOrNull ?? const [];
    final interrupted = ref.watch(interruptedRideProvider).valueOrNull;
    final suggestion = ref.watch(journeySuggestionProvider).valueOrNull;
    final window = LineWindow.around(
      ref.watch(stationRepositoryProvider).valueOrNull,
      nearest.stationId,
    );
    final line = context.palette.line(window?.lineId);
    final media = MediaQuery.of(context);
    final resume = interrupted != null && widget.onResumeRide != null;
    final phoneStopsApps =
        ref.watch(oemGuidanceProvider).valueOrNull?.needsAttention ?? false;

    // HOW MUCH THE ROWS NEED, so the line above them can give up stations
    // rather than push a ride out of the thumb's reach. An estimate: where it
    // is wrong the screen scrolls, it never clips.
    final rides = destinations.valueOrNull ?? const <JourneyRecord>[];
    final rowCount = (saved.length + rides.length).clamp(0, 3);
    final text = media.textScaler.scale(TypeScale.row) / TypeScale.row;
    final needed =
        media.padding.bottom +
        90 +
        text *
            (rides.isEmpty
                ? 150
                : rowCount * 56 +
                      (saved.length < rowCount ? 30 : 0) +
                      (saved.isEmpty ? 0 : 48)) +
        (resume ? (phoneStopsApps ? 210 : 160) * text : 0) +
        (suggestion == null ? 0 : 80 * text);

    return Scaffold(
      body: ClearOfClock(
        child: SafeArea(
          // The line is drawn up behind the status bar, so the top is ours.
          top: false,
          child: FillOrScroll(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Stack(
                  children: [
                    HomeLine(
                      window: window,
                      state: nearest.state,
                      stationName: nearest.stationName,
                      onRetry: () => unawaited(
                        ref.read(nearestStationProvider.notifier).locate(),
                      ),
                      width: media.size.width - media.padding.horizontal,
                      topInset: media.padding.top,
                      room: media.size.height - needed,
                    ),
                    Positioned(
                      top: media.padding.top + 4,
                      right: 11,
                      child: Row(
                        children: [
                          const LightSwitch(),
                          if (widget.onHistory != null)
                            IconAction(
                              key: const Key('home_history'),
                              glyph: AppGlyph.history,
                              label: 'Journey history',
                              onTap: widget.onHistory!,
                            ),
                          if (widget.onSettings != null)
                            IconAction(
                              key: const Key('home_settings'),
                              glyph: AppGlyph.sliders,
                              label: 'Settings',
                              onTap: widget.onSettings!,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // ABOVE EVERYTHING, and the only thing allowed to be. A
                      // ride the OS killed is already happening: every row under
                      // this one offers to start a journey the rider is in the
                      // middle of.
                      if (resume)
                        _ResumeOffer(
                          destinationName: _stationName(
                            interrupted.destinationId,
                          ),
                          onResume: widget.onResumeRide!,
                          onPhoneSteps: phoneStopsApps
                              ? widget.onPhoneSteps
                              : null,
                          // Handed up when there is somebody to hand it to:
                          // declining also owes History a row, which a screen
                          // cannot write.
                          onDecline: () => widget.onDeclineRide == null
                              ? unawaited(
                                  ref
                                      .read(interruptedRideProvider.notifier)
                                      .dismiss(),
                                )
                              : widget.onDeclineRide!(),
                        ),
                      destinations.when(
                        loading: () => const SizedBox.shrink(),
                        // History is a convenience, never the product. If the
                        // database will not answer, a journey can still start.
                        error: (_, _) => JourneyPill(
                          key: const Key('new_journey'),
                          label: 'New journey',
                          line: line,
                          onTap: widget.onNew,
                        ),
                        // KEYED TO JOURNEYS COMPLETED, never to routes saved.
                        data: (rides) => rides.isEmpty
                            ? _FirstRun(line: line, onStart: widget.onNew)
                            : _Destinations(
                                saved: saved,
                                rides: rides,
                                suggestion: suggestion,
                                from: nearest.stationId,
                                line: line,
                                onStartTo: widget.onStartTo,
                                onNew: widget.onNew,
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// State 1. No journey has ever completed, so there is nothing to list and
/// nothing to be clever about: say what the app does, and offer the one action.
class _FirstRun extends StatelessWidget {
  const _FirstRun({required this.line, required this.onStart});

  final Color line;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "Doze off. We'll wake you before your stop.",
          style: TextStyle(
            fontSize: TypeScale.display,
            height: 1.15,
            fontWeight: FontWeight.w600,
            color: palette.text,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Save a route at the end of your first journey and it will be one '
          'tap from here.',
          style: TextStyle(
            fontSize: TypeScale.body,
            height: 1.35,
            fontWeight: FontWeight.w600,
            color: palette.textSoft,
          ),
        ),
        const SizedBox(height: 24),
        JourneyPill(
          key: const Key('start_first_journey'),
          label: 'Start your first journey',
          line: line,
          onTap: onStart,
        ),
      ],
    );
  }
}

/// States 2 and 3, which are one list with two headings.
///
/// SAVED FIRST, THEN RECENTS, THREE ROWS IN ALL. A saved route is the rider's
/// own answer to "where do I go", so it outranks a list the app inferred.
///
/// A DESTINATION IS NEVER OFFERED TWICE. Two rows that do the same thing make
/// the rider work out whether they differ, on a platform.
class _Destinations extends ConsumerStatefulWidget {
  const _Destinations({
    required this.saved,
    required this.rides,
    required this.suggestion,
    required this.from,
    required this.line,
    required this.onStartTo,
    required this.onNew,
  });

  static const _slots = 3;

  final List<SavedRoute> saved;
  final List<JourneyRecord> rides;

  /// What the rider usually does from this platform at this hour, or null,
  /// which is the normal answer. See [JourneySuggester].
  final JourneySuggestion? suggestion;

  /// Where the rider is, or null with no fix.
  final String? from;
  final Color line;
  final void Function(String destinationStationId) onStartTo;
  final VoidCallback onNew;

  @override
  ConsumerState<_Destinations> createState() => _DestinationsState();
}

class _DestinationsState extends ConsumerState<_Destinations> {
  /// The saved routes as they were when the rider pressed Edit, or null when
  /// they are not editing. Held still so a removed route keeps its row, with
  /// Undo in it, until they press Done.
  List<SavedRoute>? _editing;
  final _removed = <String>{};

  Future<void> _remove(SavedRoute route) async {
    setState(() => _removed.add(route.label));
    final db = ref.read(appDatabaseProvider);
    // Looked up by label, because an undone removal has a new id.
    for (final current in await db.allSavedRoutes()) {
      if (current.label == route.label) await db.deleteSavedRoute(current.id);
    }
    if (mounted) ref.invalidate(savedRoutesProvider);
  }

  Future<void> _undo(SavedRoute route) async {
    setState(() => _removed.remove(route.label));
    await ref
        .read(appDatabaseProvider)
        .saveRoute(
          label: route.label,
          destinationStationId: route.destinationStationId,
          destinationName: route.destinationName,
        );
    if (mounted) ref.invalidate(savedRoutesProvider);
  }

  void _toggleEditing(List<SavedRoute> shown) => setState(() {
    _editing = _editing == null ? shown : null;
    _removed.clear();
  });

  @override
  Widget build(BuildContext context) {
    final suggestion = widget.suggestion;
    // The suggested destination is REMOVED from the lists below rather than
    // shown twice. While editing, every saved route is listed, or the one the
    // app is suggesting could never be removed.
    final suggestedId = suggestion?.destinationId;
    final editing = _editing;
    final shown =
        editing ??
        [
          for (final route in widget.saved)
            if (route.destinationStationId != suggestedId) route,
        ].take(_Destinations._slots).toList();
    final savedIds = {for (final route in shown) route.destinationStationId};
    final recents = [
      for (final ride in widget.rides)
        if (!savedIds.contains(ride.destinationId) &&
            ride.destinationId != suggestedId)
          ride,
    ].take(_Destinations._slots - shown.length).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (suggestion != null) ...[
          EnterOnce(
            key: const ValueKey('enter_suggestion'),
            index: 0,
            child: _DestinationRow(
              key: const Key('suggestion_card'),
              // "Heading home?" ONLY when the destination is the route the
              // rider labelled Home. The app does not otherwise know which of a
              // person's stations is their house.
              title: suggestion.isHome
                  ? 'Heading home?'
                  : 'Heading to ${suggestion.destinationName}?',
              // SAYS WHY, so the rider can disagree with it.
              detail: suggestion.isHome
                  ? '${suggestion.destinationName} • You usually do, around now'
                  : 'You usually do, around now',
              from: widget.from,
              to: suggestion.destinationId,
              onTap: () => widget.onStartTo(suggestion.destinationId),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (shown.isNotEmpty) ...[
          _Heading(
            'Saved',
            action: editing == null ? 'Edit' : 'Done',
            onAction: () => _toggleEditing(widget.saved),
          ),
          for (final (i, route) in shown.indexed)
            EnterOnce(
              key: ValueKey('enter_saved_${route.label.toLowerCase()}'),
              index: i + 1,
              child: editing == null
                  ? _DestinationRow(
                      key: Key('saved_route_card_${route.label.toLowerCase()}'),
                      // The LABEL leads: it is the word the rider chose. The
                      // station stays beside it, because it has to be checkable
                      // before a tap starts a ride.
                      title: route.label,
                      beside: route.destinationName,
                      from: widget.from,
                      to: route.destinationStationId,
                      onTap: () => widget.onStartTo(route.destinationStationId),
                    )
                  : _EditRow(
                      route: route,
                      removed: _removed.contains(route.label),
                      line: widget.line,
                      onRemove: () => unawaited(_remove(route)),
                      onUndo: () => unawaited(_undo(route)),
                    ),
            ),
        ],
        if (recents.isNotEmpty) ...[
          const _Heading('Recent'),
          for (final (i, ride) in recents.indexed)
            EnterOnce(
              key: ValueKey('enter_recent_${ride.destinationId}'),
              index: shown.length + i + 1,
              child: _DestinationRow(
                key: Key('destination_card_${ride.destinationId}'),
                title: ride.destinationName,
                // With no fix, the way they last came is still the best guess
                // at which line this is.
                from: widget.from ?? ride.originId,
                to: ride.destinationId,
                onTap: () => widget.onStartTo(ride.destinationId),
              ),
            ),
        ],
        const SizedBox(height: 12),
        JourneyPill(
          key: const Key('new_journey'),
          label: 'New journey',
          line: widget.line,
          onTap: widget.onNew,
        ),
      ],
    );
  }
}

/// A saved route while the rider is editing: Remove, then Undo until Done.
///
/// Nothing here starts a ride, so a thumb that misses Remove cannot.
class _EditRow extends StatelessWidget {
  const _EditRow({
    required this.route,
    required this.removed,
    required this.line,
    required this.onRemove,
    required this.onUndo,
  });

  final SavedRoute route;
  final bool removed;
  final Color line;
  final VoidCallback onRemove;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = route.label.toLowerCase();
    return _RowFrame(
      child: Row(
        children: [
          Expanded(
            child: removed
                ? Text(
                    '${route.label} removed',
                    style: TextStyle(
                      fontSize: TypeScale.row,
                      fontWeight: FontWeight.w600,
                      color: palette.textSoft,
                    ),
                  )
                : _TitleBeside(
                    title: route.label,
                    beside: route.destinationName,
                  ),
          ),
          const SizedBox(width: 12),
          removed
              ? SmallButton(
                  key: Key('undo_remove_$label'),
                  label: 'Undo',
                  line: line,
                  onTap: onUndo,
                )
              : SmallButton(
                  key: Key('remove_$label'),
                  label: 'Remove',
                  line: line,
                  onTap: onRemove,
                ),
        ],
      ),
    );
  }
}

/// The offer to pick up a ride the OS killed mid-journey.
///
/// iOS once killed the app on a moving train and told nobody: the phone in the
/// rider's pocket looked exactly like a phone doing its job. This is the only
/// place the app can ever say so. It makes the failure VISIBLE. It does not
/// make the ride safe.
///
/// NO COLOUR OF ITS OWN. Crimson means end a ride, and this starts one.
///
/// THE RIDER CHOOSES. It never resumes by itself: they may have finished the
/// trip another way, and an alarm for a journey already over is what teaches
/// riders to ignore the voice.
class _ResumeOffer extends StatelessWidget {
  const _ResumeOffer({
    required this.destinationName,
    required this.onResume,
    required this.onDecline,
    this.onPhoneSteps,
  });

  final VoidCallback? onPhoneSteps;
  final String destinationName;
  final VoidCallback onResume;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: EnterOnce(
      key: const ValueKey('enter_resume_offer'),
      index: 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Heading('Unfinished ride'),
          _DestinationRow(
            key: const Key('resume_ride_card'),
            // ASKS, because the app is not sure: it knows the ride never ended,
            // and it cannot know whether the rider is still on the train.
            title: 'Still going to $destinationName?',
            // In the rider's terms: not "the app was killed", which is our
            // problem described to somebody holding a phone on a train.
            detail: 'Travel Mode stopped before you got there',
            onTap: onResume,
          ),
          QuietAction(
            key: const Key('decline_resume_ride'),
            label: 'No, I finished this ride',
            onTap: onDecline,
          ),
          if (onPhoneSteps case final steps?)
            QuietAction(
              key: const Key('stopped_ride_steps'),
              label: 'Stop this from happening again',
              onTap: steps,
            ),
        ],
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.action, this.onAction});

  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final title = Text(
      text,
      style: TextStyle(
        fontSize: TypeScale.label,
        fontWeight: FontWeight.w600,
        color: palette.textSoft,
      ),
    );
    final action = this.action;
    if (action == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 6),
        child: title,
      );
    }
    return Row(
      children: [
        Expanded(child: title),
        Semantics(
          button: true,
          child: Pressable(
            key: const Key('edit_saved'),
            onTap: onAction!,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 64),
              alignment: Alignment.centerRight,
              child: Text(
                action,
                style: TextStyle(
                  fontSize: TypeScale.label,
                  fontWeight: FontWeight.w700,
                  color: palette.text,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The hairline above and the height every row on this screen shares.
class _RowFrame extends StatelessWidget {
  const _RowFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 55),
    padding: const EdgeInsets.symmetric(vertical: 3),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.palette.hairline)),
    ),
    alignment: Alignment.centerLeft,
    child: child,
  );
}

class _TitleBeside extends StatelessWidget {
  const _TitleBeside({required this.title, this.beside});

  final String title;
  final String? beside;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final beside = this.beside;
    final name = Text(
      title,
      style: TextStyle(
        fontSize: TypeScale.row,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: palette.text,
      ),
    );
    if (beside == null) return name;
    // Wraps rather than cuts: the station is the half that has to be read
    // before a tap starts a ride.
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        name,
        Text(
          beside,
          style: TextStyle(
            fontSize: TypeScale.body,
            fontWeight: FontWeight.w600,
            color: palette.textSoft,
          ),
        ),
      ],
    );
  }
}

/// One tap starts the ride, so the whole row is the target and there is no
/// second control on it.
class _DestinationRow extends ConsumerWidget {
  const _DestinationRow({
    super.key,
    required this.title,
    required this.onTap,
    this.beside,
    this.detail,
    this.from,
    this.to,
  });

  final String title;

  /// The station beside a saved route's label. Null on a recent row, where the
  /// title already IS the station.
  final String? beside;

  /// A second line under the title.
  final String? detail;
  final String? from;
  final String? to;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final to = this.to;
    final lines = to == null
        ? const <String>[]
        : ref.watch(rideLinesProvider((from: from, to: to, via: null)));
    final detail = this.detail;
    return Semantics(
      button: true,
      child: Pressable(
        // A HAPTIC ON THE MOST MEANINGFUL COMMIT IN THE APP: this tap hands the
        // rider's stop to their pocket. `selectionClick`, the system tick,
        // because this app's own buzzes MEAN things.
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          onTap();
        },
        child: _RowFrame(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _TitleBeside(title: title, beside: beside),
                    if (detail != null)
                      Text(
                        detail,
                        style: TextStyle(
                          fontSize: TypeScale.small,
                          fontWeight: FontWeight.w600,
                          color: palette.textSoft,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              RouteGlyph(lines: [for (final id in lines) palette.line(id)]),
              const SizedBox(width: 6),
              // Right means launches. Down is banned here: it reads as an
              // accordion.
              Transform.translate(
                offset: const Offset(5, 0),
                child: AppIcon(
                  AppGlyph.forward,
                  size: 22,
                  color: palette.textSoft,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
